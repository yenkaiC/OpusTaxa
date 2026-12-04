# Running OpusTaxa on Flinders DeepThought

This guide covers running OpusTaxa on the **Flinders University DeepThought HPC** (RHEL 10, SLURM, Apptainer). For other SLURM clusters see [hpc.md](hpc.md); for a laptop or workstation see [local.md](local.md).

On DeepThought, OpusTaxa runs every tool inside an **Apptainer (Singularity) container**. Conda is only used for Snakemake itself.

> **Where things go**
> - `/home` — small and backed up: Miniforge + the `snakemake` environment
> - `~/scratch` — large working space: the OpusTaxa clone, FASTQs, databases, results, container images
>
> `~/scratch` is a symlink to `/cluster/scratch/<FAN>`. Use `~/scratch` (not `/scratch`, which you can't write to).


## 1. Install Miniforge (once)

```bash
cd ~
wget https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh
bash Miniforge3-Linux-x86_64.sh -b -p ~/miniforge3
~/miniforge3/bin/conda init bash
source ~/.bashrc

# Use conda-forge/bioconda only (avoids the Anaconda "defaults" channel)
conda config --remove channels defaults 2>/dev/null
conda config --set channel_priority strict
```


## 2. Create the Snakemake environment (once)

Install Snakemake and the SLURM plugins **together with conda**, so all versions are solved at once. Installing the plugins afterwards with `pip` can leave `packaging` in an incompatible state between `snakemake` and `snakemake-interface-common`.

```bash
conda create -n snakemake --override-channels -c conda-forge -c bioconda \
    python=3.12 snakemake-minimal \
    snakemake-executor-plugin-slurm=2.8.0 \
    snakemake-executor-plugin-slurm-jobstep=0.6.0

conda activate snakemake
snakemake --version
python -c "import snakemake_executor_plugin_slurm; print('plugin OK')"
pip check
```

If conda can't find one of the pinned plugin versions, drop that pin and let conda choose.


## 3. Make Apptainer available on the login node (once)

Apptainer is installed on the **compute nodes** (`/usr/bin/apptainer`), but at the time of writing it is **not** on the login node. Snakemake checks for it, and pulls container images, from the login node.

> The `singularity` module (`module load singularity`) is **singularity-hpc (SHPC)**, not the container runtime. You do not need to load it.

Until the login node has Apptainer, install a copy in its own conda env and add a small wrapper to the `snakemake` env. The wrapper uses the system Apptainer wherever it exists (compute nodes) and falls back to the conda copy on the login node:

```bash
conda create -n apptainer --override-channels -c conda-forge apptainer -y

cat > ~/miniforge3/envs/snakemake/bin/apptainer <<'EOF'
#!/bin/bash
if [ -x /usr/bin/apptainer ]; then
    exec /usr/bin/apptainer "$@"
fi
exec "$HOME/miniforge3/envs/apptainer/bin/apptainer" "$@"
EOF
chmod +x ~/miniforge3/envs/snakemake/bin/apptainer
ln -sf apptainer ~/miniforge3/envs/snakemake/bin/singularity
```

Check it:

```bash
conda activate snakemake
apptainer --version          # login node: conda copy

cd ~/scratch
apptainer pull test_fastp.sif oras://quay.io/yenkai_chen_id/opustaxa_fastp:0.0.0 && echo PULL OK
rm -f test_fastp.sif
```

Keep Apptainer's cache off `/home` by adding this to `~/.bashrc`:

```bash
export APPTAINER_CACHEDIR=$HOME/scratch/.apptainer_cache
export SINGULARITY_CACHEDIR=$APPTAINER_CACHEDIR
```

Once Apptainer is installed on the login node, the wrapper switches to it automatically, so you won't need to change anything.


## 4. Clone OpusTaxa into scratch

```bash
cd ~/scratch
git clone https://github.com/yenkaiC/OpusTaxa.git
cd OpusTaxa
```


## 5. Set your SLURM account

DeepThought requires a **partition** and an **account** on every job. Find yours:

```bash
sinfo -s                                                        # partitions
sacctmgr show assoc user=$USER format=account,partition,qos -p  # your accounts
```

| Partition | Time limit | Use for |
|-----------|-----------|---------|
| `short`   | 1 day     | Default for OpusTaxa — QC, NoHuman, MetaPhlAn, SingleM, Kraken2 |
| `general` | 7 days    | Long jobs — metaSPAdes, HUMAnN, antiSMASH |

Put your account into the DeepThought profile (replace `cmph-xxx` with yours, e.g. your lab or college account):

```bash
sed -i 's/slurm_account=<your_account>/slurm_account=cmph-xxx/' config/deepthought/config.yaml
grep slurm_account config/deepthought/config.yaml
```

The profile lives at `config/deepthought/config.yaml`. It binds `/home/hpc` and `/cluster` into the containers, so both `~/scratch/...` and its real `/cluster/scratch/...` path resolve inside them.


## 6. Run Snakemake in a persistent session

Run Snakemake on the **login node**, never through `sbatch`. It submits and monitors the jobs itself.

`screen` on DeepThought needs a private socket directory (`/run/screen` has the wrong permissions). Set this up once:

```bash
mkdir -p ~/.screen && chmod 700 ~/.screen
echo 'export SCREENDIR=$HOME/.screen' >> ~/.bashrc
source ~/.bashrc
```

Then:

```bash
screen -S opustaxa            # or: tmux new -s opustaxa
conda activate snakemake      # new sessions start in (base)
cd ~/scratch/OpusTaxa
# Detach: Ctrl+A then D  (tmux: Ctrl+B then D)
# Reattach: screen -r opustaxa  (tmux: tmux attach -t opustaxa)
```

Sessions live on one login node (e.g. `hpc-login01p`). Reconnect to the same node to reattach.


## 7. Prepare input

**Local FASTQs:** put paired-end files in `Data/Raw_FastQ/`, or point to them:

```bash
--config inputFastQDirectory=$HOME/scratch/myproject/fastq
```

**SRA accessions:** list run IDs in `sra_id.txt`, one per line, and add `download_sra=true`.

> Start with 2–3 samples to check everything works.


## 8. Download databases (login node)

Download databases from the login node before the main run, and only for the modules you plan to use:

```bash
snakemake --workflow-profile config/deepthought --cores 1 --until dl_noHuman_DB
snakemake --workflow-profile config/deepthought --cores 1 --until dl_metaphlan_DB
snakemake --workflow-profile config/deepthought --cores 1 --until dl_singlem_DB
snakemake --workflow-profile config/deepthought --cores 1 --until dl_kraken2_DB
snakemake --workflow-profile config/deepthought --cores 1 \
    --until dl_humann_chocophlan dl_humann_uniref dl_humann_utility
snakemake --workflow-profile config/deepthought --cores 1 --until dl_card_DB
snakemake --workflow-profile config/deepthought --cores 1 --until antismash_download_databases
```


## 9. Run

```bash
# Always dry-run first
snakemake --workflow-profile config/deepthought --dry-run

# Default run (QC + NoHuman + MetaPhlAn + SingleM)
snakemake --workflow-profile config/deepthought

# Extra modules
snakemake --workflow-profile config/deepthought \
    --config kraken2=true humann=true metaspades=true rgi=true antismash=true

# From SRA
snakemake --workflow-profile config/deepthought --config download_sra=true
```

Monitor:

```bash
squeue -u $USER
ls .snakemake/slurm_logs/
```


## Troubleshooting

| Error | Cause | Fix |
|-------|-------|-----|
| `REMOTE HOST IDENTIFICATION HAS CHANGED` on SSH | DeepThought was rebuilt with new host keys | Verify the new fingerprint with HPC support, then `ssh-keygen -R deepthought.flinders.edu.au` |
| `mkdir: cannot create directory '/scratch'` | No `/scratch` on the new system | Use `~/scratch` (→ `/cluster/scratch/<FAN>`) |
| `invalid choice: 'slurm' (choose from local, dryrun, touch)` | SLURM plugin not installed in the active env | Rebuild the env as in step 2 |
| `snakemake requires packaging<26` / `snakemake-interface-common requires packaging>=26.1` | Plugins added with pip after Snakemake | Remove and recreate the env with conda (step 2) |
| `The apptainer or singularity command has to be available` | No Apptainer on the login node | Wrapper in step 3 |
| `Invalid partition name specified` | No partition given | Profile sets `short`; for `srun` add `-p short -A <account>` |
| `Directory '/run/screen' must have mode 777` | Login-node `screen` setup | `export SCREENDIR=$HOME/.screen` (step 6) |
| `no profile.yaml (or config.yaml) found` | Not in the OpusTaxa directory | `cd ~/scratch/OpusTaxa` first |
| `Couldn't parse config file ... expected <block end>` | Profile edited by hand (smart quotes, tabs, unexpanded `${...}`) | Check with `cat -A config/deepthought/config.yaml` |
| `unrecognized arguments: --use-singularity` (Snakemake 9) | Option renamed | Use `use-apptainer` / `apptainer-args` / `apptainer-prefix` |
