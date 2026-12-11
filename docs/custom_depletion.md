# Custom depletion: choose what to remove

By default OpusTaxa removes human reads with [NoHuman](https://github.com/mbhall88/nohuman). That suits most human-associated samples, but sometimes you need to remove something else as well, or instead:

- **another host**, such as mouse samples, a plant or a farm animal;
- **phiX**, the control DNA Illumina adds to sequencing runs, which leaks into samples and shows up as a "virus";
- **a spike-in, lab strain or other genome** you know is in your samples and don't want analysed;
- **a different human reference** from NoHuman's.

With `host_removal: custom`, OpusTaxa uses [Deacon](https://github.com/bede/deacon) instead of NoHuman. You give it a list; it removes every read that matches anything on the list. Everything after that step (taxonomic profiling, assembly, functional profiling) runs on the cleaned reads exactly as before.

NoHuman stays the default. Nothing changes unless you set `host_removal: custom`.

## Quick start

In `config/config.yaml`:

```yaml
host_removal: custom

custom_depletion:
  presets: [human, mouse, phix]
```

Then run OpusTaxa as usual. Or, without editing the file:

```bash
snakemake --workflow-profile config/deepthought \
    --config host_removal=custom 'custom_depletion={"presets":["human","mouse","phix"]}'
```

## What you can list

Everything you list is combined, and each read is checked against all of it in one pass.

### Presets (beginner)

| Preset | Removes | Where it comes from |
|---|---|---|
| `human` | Human reads | Deacon's `panhuman-1` index (3.3 GB): 47 haplotype assemblies from the Human Pangenome Reference Consortium, plus T2T-CHM13 and GRCh38 |
| `mouse` | Mouse reads | Deacon's `panmouse-1` index (4.4 GB): GRCm39 and PRJEB47108 mouse assemblies |
| `phix` | phiX174 control DNA | Bundled with OpusTaxa (5.4 kb), so no download |

`human` and `mouse` are downloaded on first use and then reused.

**Keep `human` in the list** unless you're sure your samples contain no human DNA. Handling adds human DNA to almost every sample, including mouse, plant and environmental ones. If `human` is missing, OpusTaxa prints a `NOTE` at the start of the run, but still does as you asked.

### Your own genomes (intermediate)

```yaml
custom_depletion:
  presets: [human, phix]
  genomes:
    - refs/my_host_plant.fasta     # a FASTA file: .fa, .fasta or .fna, optionally .gz
    - GCF_000001635.27             # an NCBI assembly accession: downloaded for you
```

- **FASTA files** can hold one or many sequences. Point to the file; OpusTaxa builds an index from it, which usually takes seconds to a few minutes.
- **NCBI accessions** must be *assembly* accessions starting with `GCF_` or `GCA_`, which you can find on the organism's page in [NCBI Datasets](https://www.ncbi.nlm.nih.gov/datasets/genome/). Nucleotide accessions such as `NC_001422` won't work: download those as FASTA and list the file instead. OpusTaxa downloads each genome with NCBI's `datasets` tool, records the organism and assembly name, and builds its index.

### A ready-made index (advanced)

If you already have a Deacon index, for example one built with a different human reference, add it as is:

```yaml
custom_depletion:
  presets: []
  index: /path/to/my_reference.k31w15.idx
```

It's combined with anything else you list. Build it with `deacon index build -k 31 -w 15`, the settings OpusTaxa uses for everything else.

## Downloads and offline compute nodes

`human`, `mouse` and accessions need internet once. If your cluster's compute nodes are offline, download them on the login node first. `--executor local` makes these steps run on the login node instead of being sent to SLURM:

```bash
snakemake --workflow-profile config/deepthought --executor local --cores 2 \
    --config host_removal=custom \
    --until dl_deacon_index dl_depletion_genome
```

Use your own cluster's profile in place of `config/deepthought`. (Leave out `--config host_removal=custom` if it is already set in `config/config.yaml`, and add your `custom_depletion` list the same way if it is not.) Building the index from these downloads needs no internet, so it can run as a normal job. To build it on the login node too, use `--until deacon_index_combine` instead.

Everything is cached under `Database/deacon/`:

```
Database/deacon/
├── prebuilt/      # panhuman-1, panmouse-1
├── genomes/       # downloaded accessions (+ organism and assembly name)
├── components/    # one index per FASTA / accession / phiX
└── combined/      # the merged index for your list, with a manifest of what is in it
```

The merged index is named after its contents. If you change the list, a new one is built, and samples are depleted again with it, so everything downstream reruns too. If you change it back, the old one is reused.

## Outputs

```
Data/CustomDepletion/
├── {sample}_R1_001.fastq.gz          # cleaned reads, used by every downstream tool
├── {sample}_R2_001.fastq.gz
├── custom_depletion_summary.tsv      # per sample: total, removed and kept reads, and percentages
├── summary/{sample}.json             # Deacon's own report for each sample
└── removed/                          # only with keep_removed: true
Reports/FastQC/Step_3_CustomDepletion/
Reports/MultiQC/custom_depletion_multiqc_report.html
```

These take the place of `Data/NoHuman/`, `Step_3_NoHuman/` and `nohuman_multiqc_report.html`.

**In the QC report:**
- The summary page says reads were removed with Deacon and lists what was removed.
- Each sample's **Reads removed (%)** is graded with the same limit as NoHuman's host percentage (`host_pct`, WARN above 90% by default).
- A **Custom depletion** section lists every item in the index, its source and its size.

**In `Data/opustaxa_versions.txt`:** the Deacon and NCBI `datasets` versions, plus every item that went into the index.

## Checking what was removed

To see exactly which reads were taken out, keep them:

```yaml
custom_depletion:
  presets: [human, phix]
  keep_removed: true
```

They're written to `Data/CustomDepletion/removed/`. You can classify them, for example with Kraken2, to confirm they're what you expected.

## How matching works

Deacon breaks each read into short k-mers and keeps a sample of them, called minimizers. A read pair is removed when it shares enough minimizers with the index. Both conditions below must hold, and the two reads of a pair are always kept or removed together:

```yaml
params:
  deacon:
    abs_threshold: 2       # at least this many shared minimizers
    rel_threshold: 0.01    # and at least this fraction (1%) of the read's minimizers
```

The defaults are Deacon's own, and suit most data. Raise them to remove less, or lower them to remove more.

**Microbial reads are protected in the prebuilt indexes.** When `panhuman-1` and `panmouse-1` were built, minimizers shared with bacterial and viral genomes were taken out. So a microbial read is not removed just because it looks a little like human or mouse DNA. Your own genomes don't get that protection. That rarely matters for animal or plant genomes, but think twice before adding a bacterium or virus unless you really mean to remove it.

## Things to know

- **Starting from kept reads:** `start_from: trimmed` runs Deacon on the kept trimmed reads. With `start_from: host_removed` and `host_removal: custom`, OpusTaxa reads from `Data/CustomDepletion` by default (see [Starting from kept reads or assemblies](starting_points.md)).
- **Use one method for a whole study.** NoHuman and Deacon are different methods, so don't mix them across samples you plan to compare.
- **Environmental mode:** `environmental: true` normally skips host removal. If you also set `host_removal: custom`, custom depletion still runs, which is useful for removing phiX from soil or water samples.
- **This removes reads, not taxa from results.** For microbes you want to exclude from the final tables, such as reagent contaminants, filter the result tables afterwards instead. Reads can't be brought back once removed.
- **Containers:** custom depletion uses the `deacon` container (`containers: deacon:` in `config/config.yaml`), or the `Workflow/envs/deacon.yaml` conda environment.

## Citing Deacon

> Constantinides B, Lees J, Crook DW. Deacon: fast sequence filtering and contaminant depletion. *bioRxiv* 2025. doi:10.1101/2025.06.09.658732

If you used `human` or `mouse`, also cite the Human Pangenome Reference Consortium or the mouse assemblies, as appropriate.
