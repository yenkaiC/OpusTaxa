# QC report

At the end of every run, OpusTaxa writes a QC report to `Reports/QC_Report/`:

| File | Contents |
|------|----------|
| `OpusTaxa_QC_report.pdf` | Summary, QC status by sample, batch statistics, per-sample metrics, figures, metric definitions, software and database versions |
| `qc_summary.tsv` | One row per sample: type, PASS/WARN/FAIL, counts of fails/warnings/notes, reasons |
| `qc_per_sample_metrics.tsv` | Every metric collected, one row per sample |
| `qc_batch_statistics.tsv` | n, min, Q1, median, mean, Q3, max per metric (controls excluded) |
| `qc_profiler_concordance.tsv` | Genus-level Bray-Curtis between each pair of profilers, per sample |

Only modules that were run appear in the report. A module that is switched off has no section, no columns and no figures.

## What is checked

| Section | Included when | Metrics |
|---------|---------------|---------|
| Reads & trimming | always | Raw read pairs, R1/R2 read counts match (raw and after fastp), raw Q30, % reads passing fastp, Q30 after fastp, duplication |
| Host removal | `environmental: false` | % host reads, R1/R2 match after host removal, read pairs after host removal |
| Host removal (custom depletion) | `host_removal: custom` | % reads removed by Deacon (graded with the `host_pct` limit), R1/R2 match and read pairs after depletion, plus a Custom depletion section listing everything removed against |
| Sequencing coverage | `nonpareil: true` | Nonpareil coverage, diversity (Nd), Gbp needed for ~95% coverage |
| Microbial fraction | `singlem: true` | SingleM prokaryotic fraction |
| Taxonomic profiling | each profiler run | Species richness; % unclassified (MetaPhlAn, Kraken2) |
| Contamination & controls | any profiler run | Kit-contaminant genera (%), similarity to negative controls |
| Profiler comparison | 2+ of MetaPhlAn, Sylph, Kraken2, SingleM | Genus-level Bray-Curtis per pair, and the maximum |
| Assembly | `metaspades: true` | Contigs, total size, N50, largest contig |

The main read-depth check is "Read pairs after host removal". In environmental mode it becomes "Read pairs after fastp".

Steps that were skipped for a sample because it had no data (the markers in `Reports/Skipped`) are listed against that sample. They count as a WARN for samples and as a note for negative controls.

## Statuses

- **PASS**: every check is within its limits.
- **WARN**: at least one check is outside its warning limit. Review the sample before using it.
- **FAIL**: a hard limit was breached, for example too few reads or R1/R2 read counts that differ. Exclude the sample or re-sequence it.
- **INFO**: a note that does not change the status, such as a sample treated as a control because of its name.

Checks that need no thresholds:

- **Batch outliers.** A robust z-score (median/MAD) is used when there are 8 or more samples. Only the direction that signals a problem is flagged.
- **Possible blank or failed library.** A sample with less than 5% of the batch median read depth.
- **Profile resembles a blank.** A sample with 50% or more of its profile in kit-contaminant genera.

## Controls

Controls are optional, and no particular commercial standard is assumed.

- **Confirmed controls.** These are listed in a TSV with the columns `sample` and `type` (`sample`, `negative` or `positive`). Point `qc_report_settings: sample_types:` at the file. They appear as "negative control" or "positive control".
- **Possible controls.** These are samples not in the file whose names match `blank`, `neg`, `ntc`, `ext_blank`, `empty` and similar, or `pos`, `mock`, `standard`. They appear as "possible negative" or "possible positive", with a note asking you to confirm them in the sample_types file. A "possible negative" with at least half the median sample read depth also gets a WARN to check its label. Set `negative_control_regex: ""` and `positive_control_regex: ""` to turn name matching off.

How controls are handled:

- Negative controls are not graded against the sample limits. A negative is flagged if it carries more than 10% of the median sample read depth.
- A sample is flagged if it has fewer than 10× the reads of the largest negative, or if its genus profile is at least 50% similar to a negative.
- Controls are excluded from batch statistics and outlier checks, and are grey in the figures.

## Environmental mode

With `environmental: true`:

- the host-removal section is left out
- the kit-contaminant check is off, because many of those genera are real soil and water taxa
- the Nonpareil coverage limit is not applied, because complex communities rarely reach 50%

Any of these can be turned back on in `qc_report_settings`.

## Configuring

All keys are optional:

```yaml
qcReportDirectory: Reports/QC_Report
qc_report: true

qc_report_settings:
  primary_profiler: auto       # profiler used for kit-contaminant and negative-control comparisons
  sample_types: ""             # optional controls TSV
  thresholds:
    final_read_pairs: {warn_below: 1000000, fail_below: 100000}
    host_pct:         {warn_above: 90}     # raise for biopsies / swabs
```

The `qc_report_settings` block in `config/config.yaml` lists every option with its default. Limits are written as `warn_below`, `fail_below`, `warn_above` or `fail_above`. The generic keys `species_richness` and `unclassified_pct` apply to every profiler, and a profiler-specific key such as `metaphlan_species_richness` overrides them.

To rebuild only the report from existing outputs:

```bash
snakemake --use-conda -c1 -R qc_report --allowed-rules qc_report
```

## Notes

- Read counts come from the FastQC zip files at each stage, so they don't depend on the tool logs. fastp metrics are read from `logs/fastp/{sample}.log`.
- Kraken2 and MetaPhlAn use NCBI names, and Sylph and SingleM use GTDB names. GTDB suffixes (e.g. `Bacteroides_H`) are removed before comparing, but some disagreement between profilers is expected.
