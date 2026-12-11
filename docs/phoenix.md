# Running OpusTaxa on Adelaide University's Phoenix

This guide covers Phoenix, the Adelaide University HPC. OpusTaxa runs each tool in an Apptainer container, and conda is only used for Snakemake.

> **Status (December 2026):** this guide was written from Phoenix's public documentation. The Phoenix wiki is only reachable from the university network or VPN, so some details could not be checked. Anything marked **Check** needs confirming on Phoenix itself. Step 3 shows how to check it in a few minutes. If something here is wrong, please open an issue.

**The one thing that matters most: Phoenix compute nodes have no internet access.** Anything that downloads must run on the login node *before* you submit the analysis:

- container images
- reference databases
- SRA reads, if you use `download_sra=true`

After that, the analysis jobs only read files that are already on disk. Step 6 does the downloads.


## Where things go

| Location | Use it for |
|----------|------------|
| `/home/<userid>` | Miniforge and the `snakemake` environment only. It is small (5 GB) and must not hold job data. |
| `/hpcfs/users/<userid>` | OpusTaxa, input FASTQs, databases and results |
| `/hpcfs/groups/<group>` | A shared database folder for your lab (optional) |

**Check:** run `ls /hpcfs/users/$USER` after logging in. Older Phoenix accounts used `/fast/users/<userid>` (`$FASTDIR`). If that is what you have, use it everywhere this guide says `/hpcfs/users/$USER`, and change the `-B /hpcfs` bind in `config/phoenix/config.yaml` to `-B /fast`.


## 1. Log in

```bash
ssh <userid>@phoenix.adelaide.edu.au
```

Off campus, connect to the university VPN first if the login hangs.


## 2. Install Miniforge and Snakemake

```bash
cd ~
wget https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh
bash Miniforge3-Linux-x86_64.sh -b -p ~/miniforge3
~/miniforge3/bin/conda init bash
source ~/.bashrc

conda create -n snakemake --override-channels -c conda-forge -c bioconda \
    python=3.12 snakemake-minimal \
    snakemake-executor-plugin-slurm=2.8.0 \
    snakemake-executor-plugin-slurm-jobstep=0.6.0
```

The Snakemake environment is small enough for `/home`. Keep container caches and everything else on `/hpcfs`:

```bash
echo 'export APPTAINER_CACHEDIR=/hpcfs/users/$USER/.apptainer_cache' >> ~/.bashrc
source ~/.bashrc
```


## 3. Check Phoenix (5 minutes, once)

These answers fill in the **Check** values in `config/phoenix/config.yaml`.

```bash
# a) Is Apptainer/Singularity on the login node? Snakemake pulls images from here.
which apptainer singularity
module avail 2>&1 | grep -i -E 'apptainer|singularity'

# b) Partitions, time limits, memory per node and cores
sinfo -o "%P %l %m %c"

# c) Do you need a SLURM account?
sacctmgr show assoc user=$USER format=account,partition,qos -p

# d) Confirm compute nodes have no internet (replace <partition>)
srun -p <partition> -t 00:05:00 -c 1 --mem 1G \
    bash -c 'curl -sS -m 15 -o /dev/null -w "%{http_code}\n" https://zenodo.org || echo "no internet"'

# e) Is Apptainer available on compute nodes too?
srun -p <partition> -t 00:05:00 -c 1 --mem 1G bash -c 'which apptainer singularity; apptainer --version'
```

What to do with the answers:

- **(a) and (e):**
  - If Apptainer only appears as a module, add that `module load` line to your `~/.bashrc` so both the login node and the jobs pick it up.
  - If it is on the compute nodes but not on the login node, use the wrapper in [deepthought.md, step 3](deepthought.md#3-make-apptainer-available-on-the-login-node).
- **(b):** pick a CPU partition for `slurm_partition`. Note its time limit: metaSPAdes, HUMAnN and antiSMASH are set to 48 h in the profile, so lower those runtimes if the limit is shorter. metaSPAdes asks for 180 GB, so it needs a high-memory partition if one exists.
- **(c):** if an account is listed, uncomment `slurm_account` in the profile and fill it in.
- **(d):** if this prints `200`, the compute nodes *can* reach the internet. You can then skip step 6 and let the downloads run as normal jobs.


## 4. Clone OpusTaxa and fill in the profile

```bash
cd /hpcfs/users/$USER
git clone https://github.com/yenkaiC/OpusTaxa.git
cd OpusTaxa

# Fill in the values from step 3
sed -i 's/<your_partition>/YOUR_PARTITION/' config/phoenix/config.yaml
# sed -i 's/#- "slurm_account=<your_account>"/- "slurm_account=YOUR_ACCOUNT"/' config/phoenix/config.yaml
```

To share one database folder with your lab, set it once in `config/config.yaml`:

```yaml
databaseDirectory: /hpcfs/groups/<group>/OpusTaxa_DB
```


## 5. Start a persistent session

Run Snakemake on the login node, never through `sbatch`. It has to keep running to submit and track jobs.

```bash
screen -S opustaxa          # detach: Ctrl+A then D; reattach: screen -r opustaxa
conda activate snakemake
cd /hpcfs/users/$USER/OpusTaxa
```

If `screen` complains about `/run/screen`, run `mkdir -p ~/.screen && chmod 700 ~/.screen && export SCREENDIR=~/.screen`. `tmux` also works.


## 6. Download everything on the login node

Because the compute nodes are offline, run the download rules here with `--executor local`. They then run on the login node instead of being sent to SLURM. Only include the modules you plan to use.

```bash
# Always needed: NoHuman (skip if you use environmental=true or host_removal=custom)
snakemake --workflow-profile config/phoenix --executor local --cores 2 \
    --until dl_noHuman_DB

# Taxonomic profiling
snakemake --workflow-profile config/phoenix --executor local --cores 2 \
    --until dl_metaphlan_DB dl_singlem_DB dl_kraken2_DB dl_sylph_DB dl_sylph_tax

# Optional databases: pick the ones you need
#   HUMAnN:        dl_humann_chocophlan dl_humann_uniref dl_humann_utility
#   RGI:           dl_card_DB
#   antiSMASH:     antismash_download_databases
#   geNomad:       dl_genomad_db
#   Sylph viral:   dl_sylph_viral_DB
#   Sylph strain:  dl_sylph_strain_DB
#   Custom depletion (host_removal: custom): dl_deacon_index dl_depletion_genome
snakemake --workflow-profile config/phoenix --executor local --cores 2 \
    --until dl_humann_chocophlan dl_humann_uniref dl_humann_utility dl_card_DB
```

If you are downloading from SRA, fetch the reads here too:

```bash
snakemake --workflow-profile config/phoenix --executor local --cores 4 \
    --config download_sra=true --until parallel_gzip
```

Things to know about this step:

- **Each database downloads once.** OpusTaxa skips databases that already exist, and never re-runs your samples because a database is newer than their results. If several people share `databaseDirectory`, only the first person needs to do this step.
- **Container images are pulled here too.** Snakemake pulls each tool's image on the login node the first time it is needed. That covers the download rules above and the analysis tools at the start of step 7, so the compute jobs never need the internet.
- **Expect hours, not minutes.** With every module the databases are about 200 GB (HUMAnN alone is about 52 GB). Keep `screen` running. Downloads mostly wait on the network, but unpacking HUMAnN and loading CARD use some CPU. **Check:** if Phoenix limits long processes on the login node, ask HPC support whether there is a data-transfer node or partition with internet access to use instead.
- **If a download fails,** just re-run the same command. Finished databases are skipped.


## 7. Run the analysis

Put your FASTQs in `Data/Raw_FastQ/`, or point to them with `--config inputFastQDirectory=/hpcfs/users/$USER/my_fastq`. Then:

```bash
# Optional: a quick check that containers and SLURM work, on the bundled 2-sample dataset
snakemake --workflow-profile config/phoenix --config test_mode=true

# Dry run first: it lists the jobs and confirms no download rules are left to run
snakemake --workflow-profile config/phoenix --dry-run --config metaphlan=true singlem=true

# Full run
snakemake --workflow-profile config/phoenix --config metaphlan=true singlem=true

# More modules
snakemake --workflow-profile config/phoenix \
    --config metaphlan=true kraken2=true humann=true metaspades=true rgi=true antismash=true
```

If the dry run still lists a `dl_*` rule, its database is missing. Go back to step 6 for that rule. Otherwise it will be sent to an offline compute node and fail.

To rerun later from reads or assemblies you kept (for example only `Data/NoHuman`), add `start_from=host_removed` (or `trimmed`, `assembly`) to `--config`. See [Starting from kept reads or assemblies](starting_points.md).

When the run finishes, check `Reports/QC_Report/OpusTaxa_QC_report.pdf` first. It grades every sample PASS, WARN or FAIL.


## Monitoring

```bash
squeue --me -o "%.10i %.45j %.55k %.8T %.10M"   # the rule and sample are in the comment column
ls logs/slurm/                                  # SLURM logs
ls logs/<tool>/                                 # each tool's own log, which usually says what went wrong
```


## Troubleshooting

| Symptom | Likely cause | Fix |
|---------|--------------|-----|
| A `dl_*` or `SRA_downloader` job fails within seconds, with a connection or timeout error in its log | It ran on an offline compute node | Re-run that rule on the login node (step 6) |
| `apptainer: command not found` at the start of a run | Apptainer isn't on the login node's `PATH` | Step 3a: load the module in `~/.bashrc`, or use the wrapper |
| A tool can't find its input or database | The folder isn't bound into the container | Add it to `apptainer-args` (`-B /path`) in the profile |
| Jobs stay `PENDING` with reason `PartitionTimeLimit` | Requested runtime is longer than the partition allows | Lower the runtime in `set-resources`, or use a longer partition |
| metaSPAdes is killed or never starts | Not enough memory on the node | Use a high-memory partition for `metaspades`, or lower `memory: metaspades` in `config/config.yaml` |
| `/home` quota exceeded | Caches or results landed in `/home` | Check `APPTAINER_CACHEDIR`, and keep the repo on `/hpcfs` |


## Acknowledging Phoenix

Phoenix's conditions of use ask you to acknowledge it in publications, for example: *"This work was supported with supercomputing resources provided by the Phoenix HPC service at the University of Adelaide."*

See [hpc.md](hpc.md) for the full list of modules and options, and [configuration.md](configuration.md) for database locations, threads and tool settings.
