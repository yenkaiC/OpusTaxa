# Running OpusTaxa on Flinders DeepThought

OpusTaxa runs each tool in an Apptainer container on DeepThought. Conda is only used for Snakemake.

- `/home`: Miniforge and the `snakemake` environment
- `~/scratch` (→ `/cluster/scratch/<FAN>`): OpusTaxa, data, databases, results


## 1. Install Miniforge

```bash
wget https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh
bash Miniforge3-Linux-x86_64.sh -b -p ~/miniforge3
~/miniforge3/bin/conda init bash
source ~/.bashrc
```


## 2. Create the Snakemake environment

```bash
conda create -n snakemake --override-channels -c conda-forge -c bioconda \
    python=3.12 snakemake-minimal \
    snakemake-executor-plugin-slurm=2.8.0 \
    snakemake-executor-plugin-slurm-jobstep=0.6.0
```

Install the plugins with conda as shown, not with pip afterwards. Otherwise the package versions can conflict.


## 3. Make Apptainer available on the login node

Apptainer is installed on the compute nodes but not on the login node, where Snakemake needs it to pull images. The `singularity` module doesn't help: it is singularity-hpc, not Apptainer.

This wrapper uses the system Apptainer when it exists and a conda copy otherwise:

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

echo 'export APPTAINER_CACHEDIR=$HOME/scratch/.apptainer_cache' >> ~/.bashrc
```


## 4. Clone OpusTaxa and set your account

```bash
cd ~/scratch
git clone https://github.com/yenkaiC/OpusTaxa.git
cd OpusTaxa

# Find your account
sacctmgr show assoc user=$USER format=account -p

# Add it to the profile
sed -i 's/<your_account>/YOUR_ACCOUNT/' config/deepthought/config.yaml
```

The profile sends jobs to `short` (1-day limit). It sends metaSPAdes, HUMAnN and antiSMASH to `general` (7-day limit).


## 5. Start a persistent session

Run Snakemake on the login node, not through `sbatch`. `screen` needs its own socket directory on DeepThought:

```bash
mkdir -p ~/.screen && chmod 700 ~/.screen
echo 'export SCREENDIR=$HOME/.screen' >> ~/.bashrc
source ~/.bashrc

screen -S opustaxa          # detach: Ctrl+A D, reattach: screen -r opustaxa
conda activate snakemake
cd ~/scratch/OpusTaxa
```


## 6. Run

Put your FASTQs in `Data/Raw_FastQ/`, or add SRA IDs to `sra_id.txt` and use `--config download_sra=true`.

```bash
snakemake --workflow-profile config/deepthought --dry-run
snakemake --workflow-profile config/deepthought

# Extra modules
snakemake --workflow-profile config/deepthought \
    --config kraken2=true humann=true metaspades=true rgi=true antismash=true
```

To rerun from reads or assemblies you kept from an earlier run (for example only `Data/NoHuman`), add `start_from`; see [Starting from kept reads or assemblies](starting_points.md):

```bash
snakemake --workflow-profile config/deepthought \
    --config start_from=host_removed kraken2=true
```

See [hpc.md](hpc.md) for the full list of modules and options.
