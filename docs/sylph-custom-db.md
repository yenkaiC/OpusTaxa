# Building your own Sylph database

By default, the Sylph module profiles each sample against GTDB r232: one representative genome per bacterial and archaeal species. You can instead profile against a set of genomes you choose, for example:

- your lab's isolate collection ("is our isolate in this sample, and how close is it?")
- many public strains of one pathogen, to see which known strain a sample is closest to
- a body-site or environment catalogue that GTDB covers poorly

This page covers building that database from **reference genomes you already have or can download**. Building one from genomes assembled out of your own metagenomes (MAGs) is a separate, much larger workflow and isn't covered here.

You can build two kinds of database, and most steps are shared:

| | Species-level database | Strain database |
|-|------------------------|-----------------|
| Used by | The Sylph module (`sylph: true`) | `sylph_strain: true`, for [StrainSpy](sylph-strain.md) |
| Genomes | About one per species | Many per species |
| Steps | 1–6 below | 1–5 below, then [Building a strain database](#building-a-strain-database) |

You don't need to change any OpusTaxa code. You build two files outside the pipeline and point `config/config.yaml` at them:

| File | What it is |
|------|------------|
| `my_db.syldb` | The Sylph database: sketches of your genomes |
| `my_taxonomy.tsv` | A two-column table linking each genome to a taxonomy, so OpusTaxa can produce named profiles |

## Overview

```
genomes (FASTA) --(CheckM2)--> quality-filtered
                --(dRep)-----> dereplicated
                --(GTDB-Tk)--> taxonomy table   ──┐
                --(sylph sketch -c 200)--> .syldb ─┴──> OpusTaxa config
```

Steps 2–4 are recommended but optional. For a small, hand-picked set of good-quality genomes (say, 20 complete isolate assemblies), you can go straight from step 1 to step 5 and write the taxonomy table by hand.

The commands below show typical usage. Check each tool's `--help` for the version you have installed.

## 1. Collect the genomes

You need **one FASTA file per genome**, with all of that genome's contigs in the same file. Gzipped files (`.fa.gz`, `.fna.gz`, `.fasta.gz`) are fine.

**Your own isolates:** use the assemblies directly.

**Public genomes:** the NCBI `datasets` tool is the simplest way to download them. For example, all complete *E. coli* genomes in RefSeq:

```bash
datasets download genome taxon "Escherichia coli" \
    --assembly-source RefSeq --assembly-level complete \
    --include genome --filename ecoli.zip
unzip ecoli.zip
mkdir -p genomes
mv ncbi_dataset/data/*/*_genomic.fna genomes/
```

**Name the files carefully.** The file name (without its extension) is what appears in Sylph's output and what the taxonomy table must match. Use short, unique names with only letters, numbers, `_` and `-`, and no dots or spaces before the extension:

| Good | Avoid |
|------|-------|
| `Ecoli_K12.fa.gz` | `E.coli K12.fa.gz` |
| `isolate_A01.fna` | `isolate A01 (final).fna` |
| `GCF_000005845.2_ASM584v2_genomic.fna.gz` (NCBI's own names are fine) | |

## 2. Check genome quality (recommended)

Poor or contaminated assemblies add k-mers from other organisms, which can create false hits. [CheckM2](https://github.com/chklovski/CheckM2) estimates completeness and contamination:

```bash
checkm2 database --download --path checkm2_db
checkm2 predict --threads 16 --input genomes/ -x fna.gz \
    --database_path checkm2_db/CheckM2_database/uniref100.KO.1.dmnd \
    --output-directory checkm2_out
```

A common cut-off is **≥ 90% complete and ≤ 5% contamination**. Complete isolate genomes nearly always pass. Public draft assemblies sometimes don't.

## 3. Remove near-duplicates (recommended)

When several genomes in the database are almost identical, they compete for the same k-mers. Sylph handles this, but abundances get split between them and become noisy. Dereplication keeps one genome from each group of near-identical genomes. Choose a threshold based on the resolution you want:

| ANI threshold | You get | Comparable to |
|---------------|---------|---------------|
| 95% | One genome per species | The default GTDB database |
| 99% | Distinct strains kept | The `sylph_strain` database |
| No dereplication | Every genome | Fine for a small, curated set |

With [dRep](https://github.com/MrOlm/drep), using the CheckM2 results from step 2 to choose the best genome in each group:

```bash
# dRep wants a CSV with columns genome,completeness,contamination
awk -F'\t' 'NR>1 {print $1".fna.gz,"$2","$3}' checkm2_out/quality_report.tsv \
    | sed '1i genome,completeness,contamination' > genome_info.csv

dRep dereplicate drep_out -g genomes/*.fna.gz \
    -sa 0.99 -comp 90 -con 5 --genomeInfo genome_info.csv -p 16
```

The kept genomes end up in `drep_out/dereplicated_genomes/`. Change `-sa 0.99` to `-sa 0.95` for one genome per species. [galah](https://github.com/wwood/galah) is a faster alternative for large sets.

## 4. Make the taxonomy table

OpusTaxa runs `sylph-tax` to turn Sylph's per-genome results into a MetaPhlAn-style table of taxa (`*_taxprof.tsv`), and the merged tables and QC report are built from it. For that, `sylph-tax` needs a table linking each genome to a taxonomy.

**Format:** tab-separated, two columns, no header:

```
Ecoli_K12	d__Bacteria;p__Pseudomonadota;c__Gammaproteobacteria;o__Enterobacterales;f__Enterobacteriaceae;g__Escherichia;s__Escherichia coli
Ecoli_O157	d__Bacteria;p__Pseudomonadota;c__Gammaproteobacteria;o__Enterobacterales;f__Enterobacteriaceae;g__Escherichia;s__Escherichia coli
```

- **Column 1** is the genome's file name without its extension (`Ecoli_K12` for `Ecoli_K12.fa.gz`). The full file name also works.
- **Column 2** is the taxonomy, ranks separated by `;`, each with its GTDB prefix (`d__`, `p__`, `c__`, `o__`, `f__`, `g__`, `s__`). Keep the prefixes: OpusTaxa's QC report finds genera and species by `g__` and `s__`. `sylph-tax` adds the genome itself as a final strain-level rank (`t__Ecoli_K12`).

**With GTDB-Tk.** [GTDB-Tk](https://github.com/Ecogenomics/GTDBTk) assigns taxonomy in this exact format. Its reference data is large (about 100 GB):

```bash
gtdbtk classify_wf --genome_dir drep_out/dereplicated_genomes \
    --extension fna.gz --out_dir gtdbtk_out --cpus 16 --skip_ani_screen

# Combine bacterial and archaeal results, keep the name and classification columns
tail -q -n +2 gtdbtk_out/gtdbtk.*.summary.tsv | cut -f1,2 > my_taxonomy.tsv
```

Genomes GTDB-Tk couldn't place appear as `Unclassified Bacteria` and similar. Fix those by hand, or give them a placeholder such as `...;g__Escherichia;s__Escherichia sp. isolate_A01`.

**By hand.** For a small set of isolates whose species you already know, write the table in a text editor. Any genome missing from the table is still profiled, but it appears as `NO_TAXONOMY` in the taxonomy tables.

## 5. Build the database

Sketch the genomes with [Sylph](https://github.com/bluenote-1577/sylph). Use **`-c 200`**:

```bash
ls drep_out/dereplicated_genomes/*.fna.gz > genome_list.txt
sylph sketch --gl genome_list.txt -o my_db -c 200 -t 16
```

This writes `my_db.syldb`.

> **Why `-c 200` matters.** OpusTaxa sketches every sample at Sylph's default of `-c 200`. A database sketched at a smaller value (for example `-c 100`) is rejected with an error ("value of -c is 200; this is greater than the smallest value of -c = 100 for a genome sketch"). A larger value works but detects less at low coverage. If you need a denser database, the samples must be re-sketched to match, as the viral module does with `sylph_viral_c`.

If each record in a FASTA file is a separate genome (for example, a file of viral contigs), add `-i` so each record is treated as its own genome.

Check the result:

```bash
sylph inspect my_db.syldb | head -20   # shows c: 200, k: 31 and the genome list
```

## 6. Use it in OpusTaxa

1. Copy both files into the Sylph folder of your database directory (`databaseDirectory` in `config/config.yaml`, `Database/` by default):

   ```
   Database/sylph/
   ├── my_db.syldb
   └── my_taxonomy.tsv
   ```

2. Edit the "Utilise customised database" section of `config/config.yaml`:

   ```yaml
   sylph_db_name: "my_db.syldb"
   sylph_tax_name: "/full/path/to/Database/sylph/my_taxonomy.tsv"
   ```

   - `sylph_db_name` is the file name only; OpusTaxa looks for it in `Database/sylph/`.
   - `sylph_tax_name` normally names a built-in taxonomy such as `GTDB_r232`. A file path is used as a custom table instead. Give the **full path**, and on HPC make sure it is inside a folder your container profile binds (for example `/scratch` or `/software` on Setonix).
   - `sylph_db_url` is not used: OpusTaxa only downloads the database when the file is missing.

3. Run as usual:

   ```bash
   snakemake --workflow-profile config/slurm_singularity --config sylph=true
   ```

If you've already run Sylph with the GTDB database, delete the old `Data/Sylph/*_profile.tsv` and `*_taxprof.tsv` files, or set a new `sylphDirectory`, so Snakemake re-profiles against the new database. The sample sketches are reused.

## Building a strain database

The `sylph_strain` module compares each sample against a database that keeps many genomes per species, and reports how close the strain in the sample is to each one. By default that is GTDB r220 dereplicated at 99% ANI (about 235,000 genomes). You can replace it with your own, for example every good-quality genome of the species you study plus your own isolates.

Steps 1–5 above apply, with the differences below.

### How a strain database is used differently

The strain module runs `sylph query`, not `sylph profile`. The difference shapes how you build the database:

- **Each genome is scored on its own.** `sylph profile` shares k-mers out between similar genomes and keeps the best match. `sylph query` doesn't: every genome gets its own ANI to the sample. If a sample carries *E. coli* K-12, `sylph query` reports K-12 at the highest ANI and other *E. coli* strains at lower values. That ranking of ANI values across strains is what StrainSpy tests.
- **Near-identical genomes don't distort results, but they add redundancy.** Two genomes at 99.99% ANI give almost the same ANI in every sample. That doubles the number of tests in StrainSpy and makes the database bigger, without telling you anything new.
- **Genomes of other species aren't needed.** Because each genome is scored on its own, a database of only your species of interest is valid. Relative abundances don't matter here.

### Choosing genomes

- **Cover the diversity of your species.** Include every distinct lineage you care about. A strain that isn't in the database can't be matched; the sample then shows only lower ANI values to its closest relatives.
- **Be stricter on quality than for a species database.** Contamination in a reference genome adds k-mers that aren't in the sample, which lowers that genome's ANI. At strain level the differences you care about are small (99.5% versus 99.9%), so this bias matters. Use complete or near-complete genomes (for example **≥ 95% complete and ≤ 2% contamination** in CheckM2), and prefer complete assemblies when there's a choice.

### Choosing a dereplication threshold

Dereplicate at a stricter ANI than for a species database (step 3, `-sa` in dRep):

| Threshold | Effect |
|-----------|--------|
| 99% | Matches the default `sylph_strain` database. Keeps broad lineages; very close strains are merged |
| 99.5–99.9% | Keeps finer strain differences. A good range for a single-species database |
| Above 99.9% | Little to gain: Sylph usually can't tell genomes this similar apart, especially at low coverage |

### Naming the genomes for StrainSpy

The taxonomy table has the same two-column format as in step 4, and StrainSpy's `read_taxonomy()` reads it directly. StrainSpy matches genomes by name, so column 1 must equal the name StrainSpy derives from each genome file:

- It removes the folder and the extension: `genomes/Ecoli_K12.fasta.gz` becomes `Ecoli_K12`.
- If the name contains an NCBI accession (`GCA_` or `GCF_` followed by numbers and a version), only the accession is kept: `GCF_000005845.2_ASM584v2_genomic.fna.gz` becomes `GCF_000005845.2`.
- The resulting names must be unique.

The same table also works with `sylph-tax`, so one table serves both.

### Using it in OpusTaxa

1. Copy the database and taxonomy table into `Database/sylph/` (inside your `databaseDirectory`).

2. Get the checksum of each file:

   ```bash
   md5sum Database/sylph/my_strain_db.syldb Database/sylph/my_strain_taxonomy.tsv
   ```

3. Edit `config/config.yaml`:

   ```yaml
   sylph_strain_db_name: "my_strain_db.syldb"
   sylph_strain_db_md5: "<checksum of my_strain_db.syldb>"
   sylph_strain_tax_name: "my_strain_taxonomy.tsv"
   sylph_strain_tax_md5: "<checksum of my_strain_taxonomy.tsv>"
   ```

   Here both names are file names only, not paths. **Set the checksums.** If Snakemake ever re-runs the download step (for example, because the taxonomy file is missing), that step deletes any file whose checksum doesn't match the config and downloads the GTDB file under your file's name instead. With the right checksums it keeps your files. The `sylph_strain_db_url` and `sylph_strain_tax_url` settings are not used.

4. Lower the memory if your database is small. The query loads the whole database, and the default allowance of 64 GB is sized for the 28.6 GB GTDB database. Allow a few GB more than the size of your `.syldb`:

   ```yaml
   memory:
     sylph_strain_query: 8000
   ```

5. Run:

   ```bash
   snakemake --workflow-profile config/slurm_singularity --config sylph_strain=true
   ```

The outputs and StrainSpy steps are the same as in [Strain-level profiling with Sylph](sylph-strain.md). Use your own taxonomy table with `read_taxonomy()`.

### Reading the results

- **ANI near 100% (about 99.9% or higher)** suggests the sample carries that strain, or one very close to it.
- **Lower values for every genome** of a species suggest a strain that isn't in your database.
- **Check `Eff_cov`.** At low coverage the ANI estimate is uncertain, and its confidence interval (`ANI_5-95_percentile`) is wide. Strains whose intervals overlap can't be told apart in that sample.

### Your database replaces the default

OpusTaxa queries one strain database, so with your own database set, species outside it are not analysed. `sylph query` can take several databases at once, so querying both yours and the GTDB 99% database in one run would need only a small change to the `sylph_strain_query` rule.

## Things to know

- **One database at a time.** The Sylph module profiles against a single database. To compare your custom database with GTDB, run once with each, using a different `sylphDirectory` for each run so the results don't overwrite each other.
- **Only what's in the database is detected.** Organisms with no genome in your database won't appear at all, rather than being reported as a relative. Relative abundances are shares of what was detected, not of the whole sample.
- **Detection threshold.** `sylph profile` reports genomes at ≥ 95% adjusted ANI by default. For a database of strains of one species, the reported ANI (in `*_profile.tsv` and the ANI table) is the number to look at: about 99.9% or higher suggests the same strain, and lower values suggest a related strain that isn't in your database.
- **The GTDB taxonomy is still downloaded.** The `dl_sylph_tax` step runs regardless of the taxonomy you choose. It is harmless and only runs once.
- **Provenance.** The run's provenance record lists the database and taxonomy names you set, so record what's in your database (source, date, thresholds used) alongside it.

## References

- Sylph: Shaw & Yu, *Nature Biotechnology* (2024). [Documentation](https://sylph-docs.github.io/)
- sylph-tax: [github.com/bluenote-1577/sylph-tax](https://github.com/bluenote-1577/sylph-tax)
- CheckM2: Chklovski et al., *Nature Methods* (2023)
- dRep: Olm et al., *ISME Journal* (2017)
- GTDB-Tk: Chaumeil et al., *Bioinformatics* (2022)
