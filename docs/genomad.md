# Viruses and plasmids with geNomad

[geNomad](https://portal.nersc.gov/genomad/) looks at every assembled contig and decides whether it comes from a chromosome, a plasmid or a virus. It combines marker genes with a neural network that reads the DNA sequence itself, so it can find viruses and plasmids that aren't in any reference database. It also gives viruses a taxonomy and finds proviruses (viruses integrated into a bacterial chromosome).

## Turning it on

geNomad works on assembled contigs, so it needs metaSPAdes:

```bash
snakemake --workflow-profile config/deepthought \
    --config metaspades=true genomad=true
```

The database downloads automatically on the first run. To download it ahead of time (for example on a login node), use `--until dl_genomad_db`.

## Settings

In `config/config.yaml`:

```yaml
params:
  genomad:
    splits: 8              # split the database search into chunks; raise it if jobs run out of memory
    min_score: 0.7         # minimum virus/plasmid score (0-1) for a contig to be reported
    min_number_genes: 1    # minimum genes on a contig for it to be reported
```

`min_score` is the main quality setting. The default reports anything with a score of at least 0.7. Raise it, or filter the output tables afterwards, if you want fewer, more confident calls.

## Outputs

```
Data/geNomad/
├── {sample}/contigs_summary/
│   ├── {sample}_virus_summary.tsv      # one row per viral contig
│   ├── {sample}_virus.fna              # viral contig sequences
│   ├── {sample}_virus_genes.tsv        # genes on viral contigs, with annotations
│   ├── {sample}_plasmid_summary.tsv    # one row per plasmid contig
│   ├── {sample}_plasmid.fna            # plasmid contig sequences
│   └── {sample}_plasmid_genes.tsv      # genes on plasmid contigs, with annotations
└── table/
    ├── genomad_virus_summary.tsv       # all samples, with a sample column
    └── genomad_plasmid_summary.tsv
```

The merged tables in `table/` are usually the place to start. Useful columns:

| Column | Meaning |
|--------|---------|
| `seq_name` | Contig name. Proviruses are named `<contig>\|provirus_<start>_<end>` |
| `length`, `topology` | Contig length, and whether it looks circular (a sign of a complete genome) |
| `virus_score` / `plasmid_score` | Confidence, 0 to 1 |
| `n_hallmarks` | Number of hallmark genes, such as viral capsid or plasmid replication genes. More hallmarks means stronger evidence |
| `taxonomy` | Viral taxonomy (virus table only) |
| `conjugation_genes`, `amr_genes` | Conjugation machinery and antibiotic resistance genes carried on plasmids (plasmid table only) |

Samples where metaSPAdes assembled no contigs get empty tables with headers, and a note in `Reports/Skipped`, rather than stopping the run.

## Things to keep in mind

- **Short contigs are uncertain.** Calls on contigs under a few kb rest on very few genes. For confident sets, filter on length, score and `n_hallmarks`.
- **It only sees what was assembled.** Low-abundance viruses and plasmids often don't assemble, so geNomad shows what is detectable, not everything present. For read-based gut virus profiling, see `sylph_viral` in [Taxonomic Classification](taxonomic-classification.md).
- **Licence.** geNomad's licence covers academic, research and non-commercial use only. See [LICENSE](https://github.com/yenkaiC/OpusTaxa/blob/main/LICENSE).

## Learn more

- [geNomad documentation](https://portal.nersc.gov/genomad/)
- Camargo A.P. et al. (2024). Identification of mobile genetic elements with geNomad. *Nature Biotechnology*.
