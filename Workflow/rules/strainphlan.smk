## StrainPhlAn - Strain-level metagenomic profiling (MetaPhlAn 4.2)
## Reconstructs strain phylogenies from MetaPhlAn read alignments.
## Required for engraftment analysis (e.g. FMT donor -> recipient tracking).
##
## Usage:
##   1. Run once with strainphlan: true and no species to get the list of
##      clades with enough markers across your samples:
##        Data/StrainPhlAn/print_clades_only.tsv
##   2. Pick SGBs from that list and set them in config:
##        strainphlan_species: ["t__SGB1877", "t__SGB4933"]
##
## StrainPhlAn needs a clade to be detected in at least 4 samples, so it cannot
## build a tree from small test runs.

STRAINPHLAN_DB_PKL = metaphlanDB_dir + f"/{METAPHLAN_INDEX}.pkl"
# Marker files for this run's samples only (ignores leftovers from earlier runs)
STRAINPHLAN_SAMPLE_MARKERS = " ".join(
    f"{strainphlan_dir}/consensus_markers/{s}/*.json.bz2" for s in SAMPLES)


## Step 1: consensus marker sequences for every clade in each sample.
## Writes one <sample>*.json.bz2 file per sample.
rule strainphlan_sample2markers:
    input:
        sam = metaphlan_dir + "/{sample}.sam.bz2",
        db  = ancient(metaphlanDB_dir + "/.download_complete")
    output:
        markers = directory(strainphlan_dir + "/consensus_markers/{sample}")
    conda:
        workflow.basedir + "/Workflow/envs/metaphlan.yaml"
    container:
        get_container("metaphlan")
    params:
        db_pkl = STRAINPHLAN_DB_PKL
    threads: get_threads("metaphlan")
    resources:
        mem_mb = get_mem("strainphlan_sample2markers"),
        runtime = 240
    log:
        log_dir + "/strainphlan/{sample}_sample2markers.log"
    shell:
        """
        mkdir -p {output.markers}
        sample2markers.py \
            -i {input.sam} \
            -f bz2 \
            -o {output.markers} \
            -d {params.db_pkl} \
            -n {threads} > {log} 2>&1
        """


## Helper: list the clades StrainPhlAn can build trees for with these samples.
rule strainphlan_print_clades:
    input:
        markers = expand(strainphlan_dir + "/consensus_markers/{sample}", sample=SAMPLES),
        db      = ancient(metaphlanDB_dir + "/.download_complete")
    output:
        clades = strainphlan_dir + "/print_clades_only.tsv"
    conda:
        workflow.basedir + "/Workflow/envs/metaphlan.yaml"
    container:
        get_container("metaphlan")
    params:
        db_pkl  = STRAINPHLAN_DB_PKL,
        samples = STRAINPHLAN_SAMPLE_MARKERS,
        out_dir = strainphlan_dir
    threads: get_threads("metaphlan")
    resources:
        mem_mb = get_mem("strainphlan"),
        runtime = 120
    log:
        log_dir + "/strainphlan/print_clades_only.log"
    shell:
        """
        strainphlan \
            -s {params.samples} \
            -d {params.db_pkl} \
            -o {params.out_dir} \
            -n {threads} \
            --print_clades_only > {log} 2>&1
        """


## Step 2: reference marker sequences for one species (SGB).
rule strainphlan_extract_markers:
    input:
        db = ancient(metaphlanDB_dir + "/.download_complete")
    output:
        markers = strainphlan_dir + "/db_markers/{species}.fna"
    conda:
        workflow.basedir + "/Workflow/envs/metaphlan.yaml"
    container:
        get_container("metaphlan")
    params:
        db_pkl  = STRAINPHLAN_DB_PKL,
        out_dir = strainphlan_dir + "/db_markers"
    threads: 1
    resources:
        mem_mb = get_mem("strainphlan_extract_markers"),
        runtime = 60
    log:
        log_dir + "/strainphlan/extract_markers_{species}.log"
    shell:
        """
        mkdir -p {params.out_dir}
        extract_markers.py \
            -c {wildcards.species} \
            -o {params.out_dir} \
            -d {params.db_pkl} > {log} 2>&1
        """


## Step 3: strain phylogeny for one species across all samples.
rule strainphlan:
    input:
        sample_markers = expand(strainphlan_dir + "/consensus_markers/{sample}", sample=SAMPLES),
        db_markers     = strainphlan_dir + "/db_markers/{species}.fna",
        db             = ancient(metaphlanDB_dir + "/.download_complete")
    output:
        tree = strainphlan_dir + "/output/{species}/RAxML_bestTree.{species}.StrainPhlAn4.tre"
    conda:
        workflow.basedir + "/Workflow/envs/metaphlan.yaml"
    container:
        get_container("metaphlan")
    params:
        db_pkl     = STRAINPHLAN_DB_PKL,
        samples    = STRAINPHLAN_SAMPLE_MARKERS,
        out_dir    = strainphlan_dir + "/output/{species}"
    threads: get_threads("metaphlan")
    resources:
        mem_mb = get_mem("strainphlan"),
        runtime = 480
    log:
        log_dir + "/strainphlan/{species}.log"
    shell:
        """
        mkdir -p {params.out_dir}

        strainphlan \
            -s {params.samples} \
            -m {input.db_markers} \
            -d {params.db_pkl} \
            -o {params.out_dir} \
            -c {wildcards.species} \
            -n {threads} \
            --phylophlan_mode accurate > {log} 2>&1
        """
