# Starting from kept reads or assemblies

Raw FASTQs, trimmed reads and host-removed reads take up a lot of space, and most people only keep one of them. The `start_from` setting lets a later run pick up from whatever you kept, without redoing (or needing) the earlier steps.

| `start_from` | You kept | This run does | Skipped |
|---|---|---|---|
| `raw` (default) | raw FASTQs | everything, exactly as before | nothing |
| `trimmed` | fastp output (`Data/FastP`) | NoHuman, then the modules you switch on | download, fastp |
| `host_removed` | NoHuman output (`Data/NoHuman`) | the modules you switch on | download, fastp, NoHuman |
| `assembly` | contigs (`Data/MetaSPAdes`, MEGAHIT output, or FASTA files) | contig-based modules: RGI, antiSMASH, geNomad, Prodigal-GV | everything that needs reads |

Each starting point looks in its usual output folder unless you say otherwise, so if you kept the folders where OpusTaxa put them, you only need to set `start_from`:

```bash
# Kept Data/NoHuman and deleted the rest; now add Kraken2 and an assembly
snakemake --use-conda --cores 16 \
    --config start_from=host_removed kraken2=true metaspades=true
```

On SLURM, swap `--use-conda --cores 16` for `--workflow-profile config/slurm` (or your cluster's profile) as usual.


## Tutorial: rerun from host-removed reads

This uses the two small test samples that come with OpusTaxa, so it runs on a laptop in a few minutes. It walks through the most common case: you ran OpusTaxa once, kept only the host-removed reads and the reports, and now want to run another module.

### 1. Do a normal first run

```bash
cd OpusTaxa
snakemake --use-conda --cores 4 --config test_mode=true
```

This trims the test reads with fastp, removes human reads with NoHuman and runs Nonpareil and the QC report. When it finishes you have, among other things:

```
Data/FastP/      trimmed reads
Data/NoHuman/    host-removed reads   <- the folder we keep
Reports/         FastQC, MultiQC, Nonpareil and the QC report
```

### 2. Keep what you need, delete the rest

Keep the reports from this run. A later run cannot recreate the raw-read and fastp statistics, so this is your record of them:

```bash
mv Reports Reports_first_run
rm -r Data/FastP
```

On a real project you would also delete the raw FASTQs here. (In test mode they live in `Misc/Test/`; leave those alone.)

### 3. Dry-run from the kept reads

Add SingleM this time, and do a dry run first to see what OpusTaxa plans:

```bash
snakemake --use-conda --cores 4 --dry-run \
    --config start_from=host_removed singlem=true
```

The top of the output says where it is starting from and which samples it found:

```
Detected 2 sample(s) in Data/NoHuman/:
  SRR15852922sub  ←  SRR15852922sub_R1_001.fastq.gz (standard)
  SRR15852924sub  ←  SRR15852924sub_R1_001.fastq.gz (standard)
Starting from: host_removed (Data/NoHuman)
Config values:
  Start from: host_removed
  ...
```

The job list has no `fastp_trim`, `remove_human_reads` or `raw_qc`, because those steps already happened. It does have `nohuman_qc`, which runs FastQC on the kept reads so the QC report still knows how many reads each sample has:

```
dl_singlem_DB  nohuman_qc  nonpareil_run  singlem_profile  ...  qc_report  all
```

If you see `fastp_trim` or `remove_human_reads` in the list, `start_from` was not picked up. Check the spelling.

### 4. Run it

```bash
snakemake --use-conda --cores 4 --config start_from=host_removed singlem=true
```

### 5. Check what was recorded

- `Reports/QC_Report/OpusTaxa_QC_report.pdf`: the summary page has a **Started from** line, and lists fastp and NoHuman as "not re-run; this run started from kept files". Read depth is still checked, using the FastQC counts of the kept reads.
- `Data/opustaxa_versions.txt`: the settings section records `start from: host_removed` and the input folder, and fastp is listed as not run.
- `Reports/MultiQC/` has one report, `nohuman_multiqc_report.html`, for the reads this run used.

For the raw-read and trimming statistics, use `Reports_first_run/`.

### 6. Variations

**Reads kept somewhere else.** Point `inputFastQDirectory` at them. The usual naming styles are recognised (`_R1_001`, `_R1`, `_1`, `.R1`, Illumina lane names, `.fq.gz`), as for raw reads:

```bash
snakemake --use-conda --cores 16 \
    --config start_from=host_removed \
             inputFastQDirectory=/scratch/project/kept/host_removed \
             metaphlan=true
```

**You kept the fastp output instead.** Use `trimmed`. NoHuman runs first, then your modules:

```bash
snakemake --use-conda --cores 16 --config start_from=trimmed metaphlan=true
```

**Environmental samples.** Environmental runs have no host-removal step, so their fastp reads are already analysis-ready. Use `start_from=trimmed environmental=true`. (`host_removed` with `environmental=true` is treated the same way, and OpusTaxa prints a note saying so.)

**Custom depletion.** If your kept reads came from a run with `host_removal: custom` ([Custom depletion](custom_depletion.md)), set `host_removal=custom` again: `start_from=host_removed` then reads from `Data/CustomDepletion` by default, and FastQC goes to `Step_3_CustomDepletion`. With `start_from=trimmed`, Deacon runs on the kept trimmed reads in NoHuman's place.


## Tutorial: rerun from assemblies

Assembly is the slowest step, so it is worth keeping. To try this with the test data, first run once with `metaspades=true`:

```bash
snakemake --use-conda --cores 4 --config test_mode=true metaspades=true
```

Then, with only `Data/MetaSPAdes/` kept, add RGI and geNomad:

```bash
snakemake --use-conda --cores 4 --dry-run \
    --config start_from=assembly rgi=true genomad=true
```

```
NOTE: start_from: assembly - switched off nonpareil (read-based; this run starts from assemblies)
Detected 2 assembly(ies) in Data/MetaSPAdes/:
  SRR15852922sub  ←  SRR15852922sub/contigs.fasta
  SRR15852924sub  ←  SRR15852924sub/contigs.fasta
Starting from: assembly (Data/MetaSPAdes)
```

Modules that need reads (MetaPhlAn, SingleM, Kraken2, Sylph, HUMAnN, MLP, Nonpareil, StrainPhlAn, metaSPAdes) are switched off for the run, with a `NOTE` listing any that were on. Run the same command without `--dry-run` to do it.

### Assemblies from elsewhere

Set `inputContigsDirectory`. These layouts are recognised, plain or gzipped:

```
assemblies/
├── sampleA/contigs.fasta        metaSPAdes (scaffolds.fasta alongside is used too)
├── sampleA/scaffolds.fasta
├── sampleB/final.contigs.fa     MEGAHIT
├── sampleC.fasta                one file per sample (.fasta, .fa or .fna)
├── sampleD_contigs.fa.gz        _contigs / _scaffolds files pair up
└── sampleD_scaffolds.fa.gz
```

```bash
snakemake --use-conda --cores 16 \
    --config start_from=assembly inputContigsDirectory=/scratch/project/assemblies \
             rgi=true antismash=true genomad=true prodigal_gv=true
```

Each assembly is linked into `Data/MetaSPAdes/{sample}/`, which is where the contig-based modules read from. Gzipped files are decompressed there instead. Your original files are never changed. Prodigal-GV reads scaffolds; when a sample has only one FASTA, it is used as both contigs and scaffolds.

The sample name is the folder name, or the file name without the extension and without a trailing `_contigs`, `_scaffolds` or `_assembly`.


## Things to know

- **Keep the first run's `Reports/` folder.** A run that starts from kept files cannot know the raw read counts, how much fastp removed, or how many reads were human. Those numbers are only in the first run's reports.
- **The kept reads must be paired.** Detection works as for raw reads, and a sample with only R1 is not picked up.
- **Switching off is per run.** `start_from` does not change `config/config.yaml`, so modules switched off for an assembly start are back on next time you start from reads.
- **Nothing is re-run that you did not ask for.** OpusTaxa does not load the fastp, SRA download or NoHuman rules when the run starts after them, so it will never try to recreate a deleted raw file.
- **`download_sra` and `test_mode` only apply to raw starts**, and are switched off (with a note) otherwise.


## Troubleshooting

**`WARNING: No samples detected in Data/NoHuman/`.** The reads are not in the folder that starting point uses by default. Set `inputFastQDirectory` to where they are.

**`WARNING: start_from: assembly, but no assemblies were found`.** Set `inputContigsDirectory`, and check the files use one of the layouts above.

**`start_from: '...' is not recognised`.** Use one of `raw`, `trimmed`, `host_removed` or `assembly`. (`fastp`, `nohuman` and `contigs` are accepted as aliases.)

**A module you asked for did not run.** If you started from assemblies, read-based modules are switched off; the `NOTE` at the top of the output lists them.


## See also

- [Configuring OpusTaxa](configuration.md)
- [The QC report](qc_report.md)
- [Running locally](local.md) · [Running on HPC / SLURM](hpc.md)
