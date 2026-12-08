# Strain-level analysis with StrainPhlAn

MetaPhlAn tells you which species are in a sample. StrainPhlAn goes one level further: for a species found in several samples, it compares the species' marker genes between samples and builds a tree of the strains. Samples that carry the same strain sit close together on that tree.

Typical uses:

- **Engraftment / transmission:** did the donor's strain establish in the recipient after FMT? Is a mother's strain shared with her infant?
- **Strain persistence:** is the strain in a subject at follow-up the same one as at baseline?
- **Population structure:** do strains of one species cluster by site, group or treatment?

## Before you start

- **MetaPhlAn has to run.** StrainPhlAn reuses MetaPhlAn's read alignments. Turning on `strainphlan` makes MetaPhlAn keep those alignments (`Data/MetaPhlAn/{sample}.sam.bz2`) as well, so the first run reruns MetaPhlAn on finished samples.
- **You need at least 4 samples containing the species.** StrainPhlAn cannot build a tree from fewer. The species also has to be deep enough in each sample to cover most of its marker genes, which in practice means it is one of the more abundant species there.
- **Disk space.** The alignment files are large, roughly a few hundred MB to a few GB per sample. Delete them once your trees are built if space is tight.

## Step 1: find out which species you can analyse

Run with `strainphlan` on and no species listed:

```bash
snakemake --workflow-profile config/deepthought \
    --config metaphlan=true strainphlan=true
```

This writes `Data/StrainPhlAn/print_clades_only.tsv`, listing every species with enough marker coverage in at least 4 of your samples:

| Column | Contents |
|--------|----------|
| `Clade` | The species ID used by MetaPhlAn, e.g. `t__SGB1877` |
| `Number_of_samples` | How many samples have enough coverage of it |
| `Samples` | Which samples those are |

Rows are sorted with the most widely detected species first. If the file only has a header, no species reached the 4-sample threshold. See [Troubleshooting](#troubleshooting).

### Matching an SGB to a species name

The IDs are MetaPhlAn species-level genome bins (SGBs). To see which species an SGB belongs to, search for it in a MetaPhlAn profile:

```bash
grep "t__SGB1877" Data/MetaPhlAn/table/abundance_all.txt | cut -f1
```

The clade path printed before `t__SGB1877` ends in the species name (`s__...`).

## Step 2: build the trees

Pick the SGBs you are interested in and list them in `strainphlan_species`:

```bash
snakemake --workflow-profile config/deepthought \
    --config metaphlan=true strainphlan=true \
    'strainphlan_species=["t__SGB1877","t__SGB4933"]'
```

or in `config/config.yaml`:

```yaml
strainphlan: true
strainphlan_species:
  - "t__SGB1877"
  - "t__SGB4933"
```

Each species is processed separately, so you can add more later without redoing the others.

## Outputs

```
Data/StrainPhlAn/
├── print_clades_only.tsv                      # species you can analyse (Step 1)
├── consensus_markers/{sample}/                # per-sample marker sequences (intermediate)
├── db_markers/{SGB}.fna                       # reference markers for each species (intermediate)
└── output/{SGB}/
    ├── RAxML_bestTree.{SGB}.StrainPhlAn4.tre  # the strain tree (Newick)
    ├── {SGB}.StrainPhlAn4_concatenated.aln    # marker alignment used to build the tree
    ├── {SGB}.info                             # samples, markers and filters used
    └── {SGB}.polymorphic                      # per-sample polymorphic site rates
```

**Reading the tree:** open the `.tre` file in [iTOL](https://itol.embl.de/), FigTree, or R (`ape::read.tree()` / `ggtree`). Branch length is genetic distance: samples joined by very short branches carry the same or a very closely related strain.

**The `.polymorphic` file** reports the share of polymorphic sites in each sample. A high rate suggests the sample contains more than one strain of the species, in which case StrainPhlAn reports the dominant one.

## Testing for shared strains

To call strain sharing (transmission) between samples, rather than reading it by eye from the tree, MetaPhlAn ships `strain_transmission.py`. It is not run by the pipeline because it needs a metadata file describing how your samples relate.

Write a tab-separated metadata file with a header line and four columns:

```
sampleID	subjectID	group	timepoint
donor1_d0	donor1	FMT1	t0
recip1_d0	recip1	FMT1	t0
recip1_d30	recip1	FMT1	t30
```

- `sampleID` must match the names in the `Samples` column of `print_clades_only.tsv`.
- `group` links related subjects, for example a donor and their recipient, or a mother and her infant.
- `timepoint` orders samples from the same subject.

Then run it with the MetaPhlAn container (or the `metaphlan` conda environment):

```bash
SGB=t__SGB1877
apptainer exec oras://quay.io/yenkai_chen_id/opustaxa_metaphlan:0.0.0 \
    strain_transmission.py \
        -t Data/StrainPhlAn/output/$SGB/RAxML_bestTree.$SGB.StrainPhlAn4.tre \
        -m strainphlan_metadata.tsv \
        -o Data/StrainPhlAn/output/$SGB \
        --sgb_id ${SGB#t__}
```

`--sgb_id` uses the published, species-specific threshold for calling two samples the same strain where one exists. Results are written to `transmission_events.info` in the output folder.

## Troubleshooting

**`print_clades_only.tsv` has no species.** No species had enough marker coverage in 4 or more samples. Usually the samples are too shallow, too few, or too different in composition. More sequencing depth helps more than anything else.

**`Less than 4 samples remained after filtering` in `logs/strainphlan/{SGB}.log`.** The species you listed isn't in `print_clades_only.tsv`, or is only just above the threshold. Choose one from the top of that list.

**Snakemake wants to rerun MetaPhlAn when `strainphlan` is off.** Changes to the MetaPhlAn rule can trigger this. Add `--rerun-triggers mtime` once to skip it.

**Logs** are in `logs/strainphlan/`: one per sample for marker extraction, `print_clades_only.log`, and one per species for tree building.

## Learn more

- [StrainPhlAn 4 tutorial (bioBakery)](https://github.com/biobakery/MetaPhlAn/wiki/StrainPhlAn-4.1)
- Blanco-Míguez A. et al. (2023). Extending and improving metagenomic taxonomic profiling with uncharacterized species using MetaPhlAn 4. *Nature Biotechnology*.
