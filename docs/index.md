---
title: OpusTaxa
hide:
  - navigation
  - toc
---

<div class="ot-home" markdown>

<div class="ot-main" markdown>

<div class="ot-hero" markdown>

<div markdown>

# OpusTaxa

<p class="ot-lead">OpusTaxa turns raw shotgun metagenomic reads into taxonomic, functional, and inference profiles for discoveries.</p>

</div>

<img class="ot-logo ot-only-light" src="assets/logo-dark-ink.png" alt="OpusTaxa logo">
<img class="ot-logo ot-only-dark" src="assets/logo-light-ink.png" alt="OpusTaxa logo">

</div>

## Highlights

- Start from your own FASTQ files or SRA IDs. Databases download automatically.
- Runs quality control and host contamination removal for you.
- Choose the tools you want to run, and cross-sample tables are made for you.

## Get started

1. **Get the code**

    ```bash
    git clone https://github.com/yenkaiC/OpusTaxa.git
    cd OpusTaxa
    ```

2. **Set up Snakemake**

    ```bash
    conda create -n snakemake -c conda-forge -c bioconda snakemake
    conda activate snakemake
    ```

3. **Run the test data**

    ```bash
    snakemake --use-conda --cores 4 --config test_mode=true
    ```

4. **Check the QC report and get ready for analysis**

</div>

<aside class="ot-side" markdown>

**Links**

[Browse source code](https://github.com/yenkaiC/OpusTaxa)<br>
[Report a bug](https://github.com/yenkaiC/OpusTaxa/issues)<br>
[Database status](https://github.com/yenkaiC/opustaxa-status)<br>
[Changelog](https://github.com/yenkaiC/OpusTaxa/blob/main/CHANGELOG.md)

**Citation**

<span class="ot-muted">Chen Y-K, Harker CM, Pham CM, Grundy L, Wardill HR, Roach MJ, Ryan FJ. *OpusTaxa: A Unified Workflow for Taxonomic Profiling, Assembly, and Functional Analysis of Shotgun Metagenomes.* bioRxiv 2026.</span><br>
[doi: 10.64898/2026.04.15.718825](https://doi.org/10.64898/2026.04.15.718825)

**Version**

<span class="ot-muted">0.7.0</span>

</aside>

</div>

## The pipeline

<div class="ot-map-wrap">
--8<-- "docs/assets/subway.svg"
</div>

## Next steps

<div class="ot-next" markdown>

[**New to metagenomics** <span>· what the data is and what each tool tells you</span> <em>What is metagenomics? →</em>](what-is-metagenomics.md)
[**Your own samples** <span>· from SRA IDs or your own reads</span> <em>Input options →</em>](overview.md#input)
<span class="ot-upcoming">**Analyse your results** <span>· from merged tables to figures in R or Python</span> <em>Upcoming</em></span>

</div>
