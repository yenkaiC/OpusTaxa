# Strain-level profiling with Sylph

The standard Sylph module compares each sample against one representative genome per species. `sylph_strain` instead compares it against a much larger database that keeps many genomes per species: GTDB r220 dereplicated at 99% ANI, about 235,000 genomes. For each genome Sylph reports how similar the strain in your sample is to it (containment ANI).

Those per-genome ANI values are the input for [StrainSpy](https://github.com/gtonkinhill/strainspy), an R package that tests whether strains of a species differ between groups, for example cases and controls. This is a strain-level association study across the whole microbiome, rather than a tree for one species.

### Sylph strain or StrainPhlAn?

| | `sylph_strain` | [StrainPhlAn](strainphlan.md) |
|-|----------------|-------------------------------|
| Question | Which species have strains that differ between my groups? | Are these samples carrying the same strain of this species? |
| Scope | Every species at once | One species at a time, chosen by you |
| Output | Per-genome ANI table, for statistics in R (StrainSpy) | A strain tree per species |
| Typical use | Case-control and cohort association | Engraftment, transmission, persistence |

## Turning it on

```bash
snakemake --workflow-profile config/deepthought --config sylph_strain=true
```

- **It reuses the Sylph sketches.** `sylph_strain` uses the same per-sample sketches as the standard Sylph module, so you don't need `sylph=true` as well. If both are on, each sample is only sketched once.
- **Database:** about 28.6 GB, plus a 33 MB taxonomy table. Both are downloaded on the first run and checksum-verified. To fetch them ahead of time, use `--until dl_sylph_strain_DB`.
- **Memory:** each sample's query is allowed 64 GB by default, because the database is loaded whole. Change it under `memory: sylph_strain_query:` in `config/config.yaml`.

## Settings

```yaml
params:
  sylph_strain:
    read_seq_id: 99.9   # sequence identity (%) of your reads; 99.9 suits modern Illumina data
```

The query runs `sylph query -u --read-seq-id 99.9`, the settings used by the StrainSpy authors.

## Outputs

```
Data/Sylph/
├── strain/{sample}_strain_query.tsv   # per-sample results
└── table/sylph_strain_cani.tsv        # all samples in one long table
```

Each row is one reference genome detected in one sample. Main columns:

| Column | Meaning |
|--------|---------|
| `Sample_file` | The sample (its sketch file) |
| `Genome_file` | The reference genome matched |
| `Adjusted_ANI` | Estimated ANI between the strain in your sample and that genome |
| `Eff_cov` | Estimated sequencing depth of that genome; low values mean a less certain ANI |
| `ANI_5-95_percentile` | Confidence interval for `Adjusted_ANI`; wide at low coverage |
| `Containment_ind` | Genome k-mers found in the sample over the genome's total k-mers, written as `found/total` |

The taxonomy table, `Database/sylph/sylph_DB_taxonomy_99.tsv`, links each genome to its species.

## Using your own strain database

To replace the GTDB 99% database with your own, for example many genomes of one species plus your isolates, see [Building a strain database](sylph-custom-db.md#building-a-strain-database).

## Analysing with StrainSpy

StrainSpy runs in R and is not part of the pipeline. Install it as its README describes (Bioconductor, r-universe or conda). The basic workflow:

1. Read the per-sample files from `Data/Sylph/strain/` with `read_sylph()`, together with your sample metadata. The first metadata column must hold the sample IDs as StrainSpy reads them from the Sylph files, so check those names first.
2. Drop rarely detected genomes with `filter_by_presence()`, and add taxonomy with `read_taxonomy()` using the taxonomy table above.
3. Fit the association model with `glmZiBFit()`, using a design formula such as `~ group + age`.
4. Summarise with `top_hits()` and plot with `plot_volcano()` or `plot_manhattan()`.

See the [StrainSpy README](https://github.com/gtonkinhill/strainspy) for the full arguments and a worked example.

## Learn more

- [StrainSpy](https://github.com/gtonkinhill/strainspy)
- Database: Mallawaarachchi & Tonkin-Hill, Zenodo [10.5281/zenodo.21796878](https://doi.org/10.5281/zenodo.21796878)
- [Sylph documentation](https://sylph-docs.github.io/)
