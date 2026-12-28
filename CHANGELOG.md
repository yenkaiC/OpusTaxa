# Changelog

All notable changes to OpusTaxa are recorded here. Full release notes are on the [GitHub releases page](https://github.com/yenkaiC/OpusTaxa/releases).

Each run also writes `Data/opustaxa_versions.txt`, which records the exact OpusTaxa, tool and database versions used.

## [0.7.1] - 2026-12-28

### Fixed
- **HUMAnN** with `bypass_nucleotide_search: false` failed because HUMAnN tried to run MetaPhlAn, which its container does not include. It now gets `--bypass-prescreen` and uses the profile from the `metaphlan` rule; stratified output is unaffected.
- **SingleM database download** is now resumable, runs over parallel connections (`params.singlem.download_connections`, default 4) and is md5-checked before use (`Workflow/scripts/fetch_archive.sh`). The metapackage is pinned to a versioned Zenodo record (`singlem_metapackage`, `singlem_zenodo_record`, `singlem_archive_ext`, `singlem_archive_md5`) instead of whatever is newest, and a completion marker stops reruns from deleting and re-downloading it.
- **Sylph databases** download from the maintainers' current host (`box.ywyu.net`), falling back to their Google Cloud mirror (`sylph_mirror_base`). Downloads go to a `.part` file and are renamed only on success.

### Changed
- **SingleM** stays on metapackage S6.5.0 (GTDB r232); the S7.x metapackages need a newer SingleM. SingleM container updated to `0.0.8`.
- **Bracken** pinned to 3.1 in the Kraken2 container, matching the conda environment.
- **HUMAnN** defaults to translated search only (`bypass_nucleotide_search: true`) while the focus is on stability. A future release will switch the default back to `false` for species-stratified output.

### Added
- **Documentation website**, built from `docs/` with Zensical and published to GitHub Pages (`zensical.toml`, `.github/workflows/docs.yml`).
- **Weekly tool-version check** (`.github/workflows/check-versions.yml`), which opens a `tool-update` issue when a pinned tool has a newer release.
- **Daily database status check** at [opustaxa-status](https://github.com/yenkaiC/opustaxa-status).

### Upgrade notes
- Existing results and databases are kept. A SingleM metapackage already extracted is recognised and not downloaded again.

## [0.7.0] - 2026-12-11

Includes everything listed under 0.6.1 below.

### Added
- **`start_from`: run from reads or assemblies kept from an earlier run**, so raw FASTQs do not have to be stored. Values: `raw` (default), `trimmed`, `host_removed`, `assembly`. Each reads from that stage's usual folder (`Data/FastP`, `Data/NoHuman`, `Data/MetaSPAdes`) unless `inputFastQDirectory` or the new `inputContigsDirectory` is set.
  - Modules that cannot run from the chosen point are switched off for the run, with a `NOTE` listing them.
  - Assemblies are recognised as metaSPAdes folders, MEGAHIT folders, or one FASTA per sample (`.fasta`, `.fa`, `.fna`, optionally gzipped), and are linked into `Data/MetaSPAdes/` by a new `import_assemblies` step.
  - FastQC and MultiQC run only on the read stages present; the QC report and `opustaxa_versions.txt` record the starting point.
- New guide with a hands-on tutorial: `docs/starting_points.md`.
- **Custom depletion** (`host_removal: custom`). Removes reads matching your own list with [Deacon](https://github.com/bede/deacon), in place of NoHuman:
  - presets `human`, `mouse` (Deacon's prebuilt pangenome indexes) and `phix` (bundled);
  - your own FASTA files and NCBI assembly accessions (downloaded automatically);
  - existing Deacon indexes.

  Everything listed is merged into one cached index, and every downstream module uses the cleaned reads. The QC report lists what was removed against and grades the percentage removed; the versions file records each item. Guide: `docs/custom_depletion.md`.
- New container and conda environment `deacon` (Deacon 0.20.0 + NCBI datasets).

### Changed
- `opustaxa_versions.txt` now lists fastp and FastQC/MultiQC under "Modules enabled", and as not run when the run started after them.
- **Bracken** pinned to 3.1 (Kraken2 container `0.0.7`).
- HPC guides (`hpc.md`, `phoenix.md`, `custom_depletion.md`) now list every download step to run on the login node when compute nodes are offline, including Sylph, geNomad and custom depletion.
- `LICENSE` now covers Deacon, the NCBI Datasets CLI, Deacon's prebuilt human and mouse indexes, NCBI genome downloads and the bundled phiX174 sequence.
- `CITATION.cff` updated to 0.7.0.

### Fixed
- The offline-download command in `docs/custom_depletion.md` used the SLURM profile without `--executor local`, so the downloads would have been sent to compute nodes.

### Upgrade notes
- The default (`start_from: raw`) plans exactly the same jobs as before. On an existing results folder, the next run re-makes only the MultiQC reports, `opustaxa_versions.txt` and the QC report (a few seconds), because their settings changed.
- NoHuman remains the default host removal; with `host_removal: nohuman` the jobs, QC report and versions file are the same as before custom depletion was added.

## [0.6.1] - 2026-12-11

### Added
- **QC report.** Every run now ends with `Reports/QC_Report/OpusTaxa_QC_report.pdf` and four TSV tables (`qc_summary.tsv`, `qc_per_sample_metrics.tsv`, `qc_batch_statistics.tsv`, `qc_profiler_concordance.tsv`).
  - Each sample is graded PASS, WARN or FAIL on read depth, R1/R2 read counts, Q30, duplication, host %, Nonpareil coverage, SingleM microbial fraction, richness, % unclassified, kit contaminants, similarity to negative controls and assembly statistics.
  - When two or more profilers are run, they are compared at genus level (Bray-Curtis).
  - On by default. Switch off with `qc_report=false`; configure with `qc_report_settings`.
- **StrainPhlAn helper.** A new step writes `Data/StrainPhlAn/print_clades_only.tsv`, listing the SGBs with enough markers across your samples to build a tree.
- New guides: `docs/qc_report.md`, `docs/strainphlan.md`, `docs/genomad.md`, `docs/sylph-strain.md` and `docs/sylph-custom-db.md`.
- `CHANGELOG.md` (this file).
- A "Citing the tools" section in the README, with a reference for every tool.
- A reference database licence notice in `LICENSE`.

### Changed
- **StrainPhlAn** reworked for MetaPhlAn 4.2. When `strainphlan: true`, MetaPhlAn also writes `.sam.bz2` alignments for StrainPhlAn. StrainPhlAn now uses only the current run's samples and follows `metaphlan_index`.
- **geNomad output files renamed** to `{sample}_virus.fna`, `{sample}_plasmid.fna`, `{sample}_virus_genes.tsv` and `{sample}_plasmid_genes.tsv`. They were previously `_viruses…` and `_plasmids…`.
- **Licence notice** now covers every tool and states the geNomad, CARD and antiSMASH terms precisely. The copyright holder is now Yen-Kai Chen.
- `CITATION.cff` updated to the current release.
- `docs/database_info.txt` now includes geNomad and Sylph strain, adds a licence for each database, and uses a placeholder path.
- `docs/configuration.md` now documents the QC report, the complete list of flags, and newer tool parameters.
- Module tables in the README and docs now include the QC report. Several wrong defaults were fixed: NoHuman and Nonpareil are on by default.

### Fixed
- geNomad database download location (was nested one directory too deep).
- geNomad per-sample file renaming.

### Removed
- **Hecatomb**, including its rules, config (`config/hecatomb/config.yaml`) and conda environments.

### Upgrade notes
- Update any downstream scripts that read the old geNomad file names.
- Turning on StrainPhlAn re-runs MetaPhlAn, because MetaPhlAn now has to produce the SAM alignments.
- The QC report needs a small new conda environment or container on first use.

## [0.6.0] - 2026-12-04

### Added
- **Run provenance.** Every run writes `Data/opustaxa_versions.txt`. It records the OpusTaxa version, the version of each enabled tool, and the version of each database found on disk (declared and installed).
- **Sylph strain-level profiling** (`sylph_strain=true`). Runs `sylph query` against GTDB r220 dereplicated at 99% ANI and writes per-sample containment ANI and a merged `sylph_strain_cani.tsv`. The download is md5-checked.
- **MetaPhlAn read-count tables**: `counts_all.txt`, `counts_species.txt` and `library_sizes.txt`.
- **Prodigal-GV per-gene table**: `prodigal_gv_genes.tsv.gz`.
- **Negative controls and low-biomass samples.** Kraken2, Bracken, Sylph, RGI, Prodigal-GV and geNomad now write empty, correctly formatted outputs instead of failing. Skipped samples are listed in `Reports/Skipped/skipped_samples.tsv`.
- **Per-rule memory** via the `memory:` block in `config/config.yaml`.
- **MetaSPAdes thread cap** based on available memory (`mb_per_thread`).
- **Flinders DeepThought** profile (`config/deepthought/`) and guide (`docs/deepthought.md`).

### Changed
- **HUMAnN**
  - Nucleotide search is back on by default (`bypass_nucleotide_search: false`), which restores species-stratified output.
  - `memory_use` now defaults to `minimum`.
  - DIAMOND options are configurable.
  - Each sample is normalised to CPM before tables are joined.
- **MetaPhlAn** now runs with `-t rel_ab_w_read_stats`.
- **fastp** drops reads shorter than `length_required` (default 25).
- **Bracken** skips samples with fewer than `min_reads` (default 100) at the target level.
- **geNomad** uses the BioContainers image by default.
- The Pawsey guide has been updated for `pawseyenv/2025.08`.
- The taxonomic classification guide has been rewritten.

### Fixed
- antiSMASH database download now checks itself and repairs incomplete components.
- Sylph viral profiling and merging.

## [0.5.2] - 2026-10-15

### Added
- SRA accessions are checked against ENA before the run. Missing or single-end runs are skipped and reported in `logs/sra/sra_skipped.tsv`. Turn off with `sra_validate=false`.

### Changed
- Clearer HUMAnN log output.

## [0.5.1] - 2026-10-09

### Added
- **Environmental mode** (`environmental=true`): skips human read removal for host-free samples.

### Changed
- Nonpareil is on by default.

### Fixed
- Sylph with a custom database location.
- antiSMASH database location.

## [0.5.0] - 2026-10-07

### Added
- **Sylph** taxonomic profiling (GTDB r232) with merged abundance and ANI tables.
- **Sylph viral** profiling (UHGV).
- **Nonpareil** sequencing coverage estimation.
- Shared database directory (`databaseDirectory`). Existing databases are not re-downloaded or re-triggered.
- Throttled database downloads on SLURM (at most 2 at once; the NoHuman database is exempt).
- Configurable MetaPhlAn index and Sylph databases.
- antiSMASH KnownClusterBlast, with MIBiG accessions in the summary table.
- Configurable NoHuman confidence threshold.
- Test mode (`test_mode=true`), using a bundled two-sample dataset.
- Pawsey Setonix beginner's guide, configuration guide and `docs/database_info.txt`.

### Changed
- **MetaPhlAn and SingleM are off by default.** A default run now does QC and host removal only.
- SingleM updated to 0.21.4, with metapackage S6.5.0 (GTDB r232).
- Trimmed reads are kept instead of deleted.
- The default SLURM `jobs` limit has dropped from 50 to 5.
- SLURM logs are written to `logs/slurm/`.
- Resource allocations tuned across most tools.

### Fixed
- antiSMASH no longer fails on samples with no contigs.
- Container bind mounts now resolve to physical paths.
- MetaSPAdes keeps its internal log, and cleanup of intermediate files is safer.

## [0.4.0] - 2026-04-24

### Added
- **Singularity/Apptainer containers** for all core tools (`use_containers: true`), with pre-built images on Quay.io and `build_containers.sh`.
- **Prodigal-GV** gene prediction on MetaSPAdes contigs.
- Configurable tool parameters in `config/config.yaml`: Bracken, antiSMASH, RGI, and threads per tool.
- NoHuman summary table.
- Separate tutorials for local and HPC/SLURM runs.
- MIT licence.

### Changed
- FASTQ sample detection now accepts Illumina bcl2fastq, SRA, ENA and dot-separated naming.

## [0.3.0] - 2026-03-10

First stable release.

- **QC and preprocessing**: fastp, NoHuman, FastQC, MultiQC.
- **Taxonomic profiling**: MetaPhlAn 4, SingleM, Kraken2 + Bracken.
- **Functional and specialised analyses**: HUMAnN 3.9, metaSPAdes, RGI, antiSMASH and Microbial Load Predictor.
- **Workflow**: checkpoint-based database downloads, configurable input directory, modular config flags, and SLURM support.
