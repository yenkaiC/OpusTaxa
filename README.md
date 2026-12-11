# OpusTaxa: Streamlining Metagenome Discoveries
OpusTaxa is an easy‑to‑use pipeline that helps you process shotgun metagenomic data from raw reads to final results. Simply provide your FASTQ files or SRA IDs, and it handles the rest: downloading data and databases, performing quality checks, removing human reads, profiling the microbiome, assembling the metagenome, and running functional analysis. Results are saved as clean tables ready for downstream exploration. OpusTaxa delivers a clear, reproducible, best‑practice workflow without requiring advanced coding or bioinformatics experience.

OpusTaxa has built‑in integration with the Sequence Read Archive (SRA) API, which makes it straightforward to reanalyse published datasets alongside your own.

<img src="/Misc/OpusTaxa_subway_31Aug2026.png" alt="OpusTaxa Subway Plot" title="OpusTaxa Subway Plot">

## Summary of pipeline
1. **Public Dataset Downloading** with [SRA Toolkit](https://github.com/ncbi/sra-tools)
    - Parallel downloading
    - Parallel compression with [pigz](https://github.com/madler/pigz)
    - Or provide your own local files!
2. **Quality Control** with [fastp](https://github.com/OpenGene/fastp)
    - Filters out low-quality reads
3. **Host Read Removal** with [NoHuman](https://github.com/mbhall88/nohuman)
    - Or remove your own list (mouse, phiX, your genomes or NCBI accessions) with [Deacon](https://github.com/bede/deacon) ([guide](docs/custom_depletion.md))
4. **Quality Reports** with [FastQC](https://github.com/s-andrews/FastQC)
    - Quality control reports at each step (raw, trimmed and filter)
    - Aggregates FastQC reports with [MultiQC](https://github.com/MultiQC/MultiQC)
    - Coverage/redundancy estimation with [Nonpareil](https://github.com/lmrodriguezr/nonpareil)
    - Per-sample **QC report** ([guide](docs/qc_report.md))
5. **Taxonomic Profiling** with
    - [Metaphylan](https://github.com/biobakery/MetaPhlAn)
    - [SingleM](https://wwood.github.io/singlem/)
    - [Kraken2](https://github.com/DerrickWood/kraken2) and [Bracken](https://github.com/jenniferlu717/Bracken)
    - [Sylph](https://sylph-docs.github.io/) Also with **Average Nucleotide Identity (ANI)**, **sylph viral**, and **sylph strain** ([guide](docs/sylph-strain.md))
    - Strain-level trees with [StrainPhlAn](https://github.com/biobakery/MetaPhlAn/wiki/StrainPhlAn-4.1) ([guide](docs/strainphlan.md))
6. **Metagenomic Assembly** with [MetaSPAdes](https://github.com/ablab/spades)
7. **Gene Prediction** with [Prodigal-GV](https://github.com/apcamargo/prodigal-gv)
    - Gene/protein prediction on assembled contigs
    - Virus and plasmid identification with [geNomad](https://github.com/apcamargo/genomad) ([guide](docs/genomad.md))
8. **Functional Profiling** with
    - [HUMAnN 3.9](https://huttenhower.sph.harvard.edu/humannn)
    - [RGI (Resistance Gene Identifier)](https://github.com/arpcard/rgi/tree/master)
    - [antiSMASH](https://github.com/antismash/antismash)
9. **Inference Analysis** with [Microbial Load Predictor](https://github.com/grp-bork/microbial_load_predictor)

## Quick Start
```bash
# 1. Clone the repository
git clone https://github.com/yenkaiC/OpusTaxa.git
cd OpusTaxa

# 2. Create and activate Snakemake environment
conda create -n snakemake -c conda-forge -c bioconda snakemake
conda activate snakemake

# 3. Test with dry-run (does not download, only checks whether the operation will run correctly)
snakemake --use-conda --dry-run --cores 1

# 4. (Optional) Real test run on the bundled mini dataset (2 samples, 100k reads each, in Misc/Test/Raw_FastQ). Checks that containers, dependencies and core steps execute. Note: the first run also downloads the NoHuman database.
snakemake --use-conda --cores 4 --config test_mode=true
```

## Usage
### 1. Prepare Input Data

OpusTaxa accepts two input methods:

**Option A: Local FASTQ files**<br>
Place your paired-end FASTQ files in `OpusTaxa/Data/Raw_FastQ/`:<br>
```bash
OpusTaxa/Data/Raw_FastQ/
├── sample1_R1_001.fastq.gz
├── sample1_R2_001.fastq.gz
├── sample2_R1_001.fastq.gz
└── sample2_R2_001.fastq.gz
```
Or specify location via command line:
```bash
snakemake --workflow-profile config/slurm \
    --config inputFastQDirectory=/path/to/your/data
```

**Supported filename formats** (auto-detected and standardised):
| Pattern | Example | Source |
|---------|---------|--------|
| `{sample}_S#_L###_R1_001.fastq.gz` | `MySample_S1_L001_R1_001.fastq.gz` | Illumina bcl2fastq |
| `{sample}_S#_R1_001.fastq.gz` | `MySample_S1_R1_001.fastq.gz` | Illumina (no lane) |
| `{sample}_R1_001.fastq.gz` | `MySample_R1_001.fastq.gz` | Standard |
| `{sample}_R1.fastq.gz` | `MySample_R1.fastq.gz` | Simple paired |
| `{sample}_1.fastq.gz` | `SRR12345_1.fastq.gz` | SRA / ENA |
| `{sample}.R1.fastq.gz` | `MySample.R1.fastq.gz` | Dot-separated |
| `{sample}.1.fastq.gz` | `MySample.1.fastq.gz` | Dot-separated |

Both `.fastq.gz` and `.fq.gz` extensions are accepted. Non-standard filenames are automatically symlinked to the internal convention (`{sample}_R1_001.fastq.gz`) — your original files are not modified.

**Option B: SRA accessions**<br>
Add your SRA run IDs to the `sra_id.txt` file in the `OpusTaxa` folder, one per line:
```
SRR27916045
SRR27916046
SRR27916047
```
**Note:** Start with 2-3 samples to test before running your full dataset. If the sample has already been processed, OpusTaxa will recognise it and will not re-run. 

### 2. Run the Pipeline

> **New to OpusTaxa or running on a cluster?** Read the full tutorial before running:
> - [Running locally](docs/local.md)
> - [Running on HPC / SLURM](docs/hpc.md) ← **start here if you are on a cluster**
> - [Configuring OpusTaxa](docs/configuration.md)
> - [Starting from kept reads or assemblies](docs/starting_points.md) (rerun without the raw FASTQs)

Use `--config` to toggle modules or change settings:

```bash
# Local
snakemake --use-conda --cores 16
snakemake --use-conda --cores 16 --config metaphlan=true # Example of a run where Metaphlan and QC was runned.

# HPC / SLURM
snakemake --workflow-profile config/slurm
snakemake --workflow-profile config/slurm --config singlem=true # Only run SingleM (and QC).
```

### 3. Access Results

Results are organised in the `Data/` and `Reports/` directories:
The tables from MetaPhlAn, SingleM, Kraken2, and HUMAnN are abundances merged across all samples
```
OpusTaxa/
├── Data/
│   ├── Raw_FastQ/          # Raw reads
│   ├── FastP/              # Quality-trimmed reads
│   ├── NoHuman/            # Host-filtered reads
│   ├── CustomDepletion/    # Reads after custom depletion (host_removal: custom, replaces NoHuman/)
│   │   ├── Table/          # Host-read percentage   
│   ├── MetaPhlAn/          
│   │   ├── Table/          # Relative abundance table
│   ├── SingleM/            # Microbial Fractions
│   │   ├── Table/          # Profile tables in different taxonomic orders
│   ├── Kraken2/            
│   │   ├── Table/          # Bracken table (relative-abundance)
│   ├── Sylph/              
│   │   ├── Table/          # Sylph ANI and taxonomic profiles (+ viral, strain-level)
│   ├── StrainPhlAn/        # Strain trees (see docs/strainphlan.md)
│   ├── HUMAnN/
│   │   ├── merged/         # Abundance tables of gene-families and pathways (normalised, stratified and unstratified)
│   ├── MetaSPAdes/         # Metagenome Assemblies
│   ├── ProdigalGV/         # Predicted proteins, genes and gene annotations
│   ├── geNomad/            # Viruses and plasmids
│   │   ├── table/ 
│   ├── AntiSMASH/          # Biosynthetic Gene Clusters
│   │   ├── Table/ 
│   ├── RGI/                # Antibiotic Resistance Genes
│   │   ├── Table/ 
│   └── MLP/                # Predicted Microbial Load
└── Reports/
    ├── FastQC/             # Individual QC reports
    │   ├── Step_1_Raw/
    │   ├── Step_2_FastP/
    │   └── Step_3_NoHuman/
    ├── MultiQC/            # Aggregated reports
    │   ├── raw_multiqc_report.html
    │   ├── fastp_multiqc_report.html
    │   └── nohuman_multiqc_report.html
    ├── Nonpareil/
    │   └── table/          # Coverage/redundancy tables and curves
    ├── QC_Report/          # OpusTaxa_QC_report.pdf + per-sample QC tables (see docs/qc_report.md)
    └── Skipped/            # Samples/tools skipped for lack of data (skipped_samples.tsv)
```

Every run also writes `Data/opustaxa_versions.txt`, recording the OpusTaxa version and the version of every tool and database used.

## Resource Requirements

### Minimum (for testing)
- **CPU:** 4 cores
- **RAM:** 16 GB
- **Storage:** 100 GB

### Recommended (for production)
- **CPU:** 8+ cores
- **RAM:** 40+ GB (100 GB for MetaSPAdes, 64GB for HUMAnN)
- **Storage:** 500 GB (depends on dataset size)

## Citation

If you use OpusTaxa, please cite:

> Chen Y-K, Harker CM, Pham CM, Grundy L, Wardill HR, Roach MJ, Ryan FJ. *OpusTaxa: A Unified Workflow for Taxonomic Profiling, Assembly, and Functional Analysis of Shotgun Metagenomes.* bioRxiv 2026. doi: [10.64898/2026.04.15.718825](https://doi.org/10.64898/2026.04.15.718825)

### Citing the tools

OpusTaxa runs other people's software and databases. **Please also cite each tool you enabled** alongside the OpusTaxa preprint. The exact tool and database versions used in your run are recorded in `Data/opustaxa_versions.txt`, which you can copy straight into your methods.

**Preprocessing and QC**
- **fastp**: Chen S, Zhou Y, Chen Y, Gu J. fastp: an ultra-fast all-in-one FASTQ preprocessor. *Bioinformatics* 2018;34(17):i884–i890. doi: [10.1093/bioinformatics/bty560](https://doi.org/10.1093/bioinformatics/bty560)
- **NoHuman**: Hall MB, Coin LJM. Pangenome databases improve host removal and mycobacteria classification from clinical metagenomic data. *GigaScience* 2024;13:giae010. doi: [10.1093/gigascience/giae010](https://doi.org/10.1093/gigascience/giae010)
- **Deacon** (with `host_removal: custom`): Constantinides B, Lees J, Crook DW. Deacon: fast sequence filtering and contaminant depletion. *bioRxiv* 2025. doi: [10.1101/2025.06.09.658732](https://doi.org/10.1101/2025.06.09.658732)
- **FastQC**: Andrews S. FastQC: a quality control tool for high throughput sequence data. 2010. https://www.bioinformatics.babraham.ac.uk/projects/fastqc/
- **MultiQC**: Ewels P, Magnusson M, Lundin S, Käller M. MultiQC: summarize analysis results for multiple tools and samples in a single report. *Bioinformatics* 2016;32(19):3047–3048. doi: [10.1093/bioinformatics/btw354](https://doi.org/10.1093/bioinformatics/btw354)
- **Nonpareil**: Rodriguez-R LM, Gunturu S, Tiedje JM, Cole JR, Konstantinidis KT. Nonpareil 3: fast estimation of metagenomic coverage and sequence diversity. *mSystems* 2018;3(3):e00039-18. doi: [10.1128/mSystems.00039-18](https://doi.org/10.1128/mSystems.00039-18)
- **SRA Toolkit** (if downloading from SRA): NCBI SRA Toolkit. https://github.com/ncbi/sra-tools

**Taxonomic profiling**
- **MetaPhlAn 4 / StrainPhlAn 4**: Blanco-Míguez A, *et al.* Extending and improving metagenomic taxonomic profiling with uncharacterized species using MetaPhlAn 4. *Nat Biotechnol* 2023;41:1633–1644. doi: [10.1038/s41587-023-01688-w](https://doi.org/10.1038/s41587-023-01688-w)
- **SingleM**: Woodcroft BJ, *et al.* Comprehensive taxonomic identification of microbial species in metagenomic data using SingleM and Sandpiper. *Nat Biotechnol* 2025. doi: [10.1038/s41587-025-02738-1](https://doi.org/10.1038/s41587-025-02738-1)
- **Kraken2**: Wood DE, Lu J, Langmead B. Improved metagenomic analysis with Kraken 2. *Genome Biol* 2019;20:257. doi: [10.1186/s13059-019-1891-0](https://doi.org/10.1186/s13059-019-1891-0)
- **Bracken**: Lu J, Breitwieser FP, Thielen P, Salzberg SL. Bracken: estimating species abundance in metagenomics data. *PeerJ Comput Sci* 2017;3:e104. doi: [10.7717/peerj-cs.104](https://doi.org/10.7717/peerj-cs.104)
- **Sylph** (including viral and strain modes): Shaw J, Yu YW. Rapid species-level metagenome profiling and containment estimation with sylph. *Nat Biotechnol* 2024. doi: [10.1038/s41587-024-02412-y](https://doi.org/10.1038/s41587-024-02412-y)

**Assembly and contig-based analysis**
- **metaSPAdes**: Nurk S, Meleshko D, Korobeynikov A, Pevzner PA. metaSPAdes: a new versatile metagenomic assembler. *Genome Res* 2017;27(5):824–834. doi: [10.1101/gr.213959.116](https://doi.org/10.1101/gr.213959.116)
- **Prodigal-GV**: Camargo AP, *et al.* (geNomad paper below) and Hyatt D, *et al.* Prodigal: prokaryotic gene recognition and translation initiation site identification. *BMC Bioinformatics* 2010;11:119. doi: [10.1186/1471-2105-11-119](https://doi.org/10.1186/1471-2105-11-119)
- **geNomad**: Camargo AP, Roux S, Schulz F, *et al.* Identification of mobile genetic elements with geNomad. *Nat Biotechnol* 2024;42:1303–1312. doi: [10.1038/s41587-023-01953-y](https://doi.org/10.1038/s41587-023-01953-y)
- **RGI / CARD**: Alcock BP, *et al.* CARD 2023: expanded curation, support for machine learning, and resistome prediction at the Comprehensive Antibiotic Resistance Database. *Nucleic Acids Res* 2023;51(D1):D690–D699. doi: [10.1093/nar/gkac920](https://doi.org/10.1093/nar/gkac920)
- **antiSMASH**: Blin K, *et al.* antiSMASH 8.0: extended gene cluster detection capabilities and analyses of chemistry, enzymology, and regulation. *Nucleic Acids Res* 2025;53(W1):W32–W38. doi: [10.1093/nar/gkaf334](https://doi.org/10.1093/nar/gkaf334)

**Functional profiling and inference**
- **HUMAnN 3**: Beghini F, *et al.* Integrating taxonomic, functional, and strain-level profiling of diverse microbial communities with bioBakery 3. *eLife* 2021;10:e65088. doi: [10.7554/eLife.65088](https://doi.org/10.7554/eLife.65088)
- **Microbial Load Predictor**: Nishijima S, *et al.* Fecal microbial load is a major determinant of gut microbiome variation and a confounder for disease associations. *Cell* 2025;188(1):222–236.e15. doi: [10.1016/j.cell.2024.10.022](https://doi.org/10.1016/j.cell.2024.10.022)

**Reference databases.** Cite the databases too, for example GTDB (used by SingleM and Sylph), UniRef (HUMAnN), MIBiG (antiSMASH), UHGV (Sylph viral) and the HPRC (NoHuman). Each database's licence and source is listed in [LICENSE](LICENSE) and [docs/database_info.txt](docs/database_info.txt).

### Changes between versions
See [CHANGELOG.md](CHANGELOG.md).

### Things to note
- OpusTaxa currently only accepts paired reads.<br>
- OpusTaxa should be only fed with Illumina or MGI based sequences. Please do not supply long reads or old read tech like 454 sequencing
- We've configured HUMAnN to run only on the forward read due to drawbacks of collapsing forward and reverse read together.<br>
- Databases (for selected tools) are downloaded automatically on first run.
- Small Datasets are not recommended for Microbial Load Predictor (MLP)
- Microbial Load Predictor was trained only with faecal samples, so may not be suitable for saliva, skin, and other sample types. As the smaples trained were all from adults, there may be uncertainties with children stood samples. 