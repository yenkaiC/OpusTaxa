METAPHLAN_INDEX = config.get("metaphlan_index", "mpa_vJan25_CHOCOPhlAnSGB_202503")

## Download metaphylan Database
rule dl_metaphlan_DB:
    output: 
        done = metaphlanDB_dir + "/.download_complete"
    conda: 
        workflow.basedir + '/Workflow/envs/metaphlan.yaml'
    container:
        get_container("metaphlan")
    resources:
        mem_mb = get_mem("dl_metaphlan_DB"),
        runtime = 1440,
        db_download = 1
    threads: 2
    params:
        db_dir = metaphlanDB_dir
    log:
        log_dir + "/metaphlan/databaseDL.log"
    shell:
        """
        metaphlan --install --index {METAPHLAN_INDEX} --db_dir {params.db_dir} 2> {log}
        touch {output.done}
        """

## Run MetaPhlAn
# outputs a bowtie and an abundance profile file
rule metaphlan:
    input:
        r1 = reads_dir + "/{sample}_R1_001.fastq.gz",
        r2 = reads_dir + "/{sample}_R2_001.fastq.gz",
        db = ancient(metaphlanDB_dir + "/.download_complete")
    output:
        profile = metaphlan_dir + "/{sample}_profile.txt",
        bowtie = metaphlan_dir + "/{sample}_bowtie.bz2",
        # StrainPhlAn needs the full read alignments (SAM), which --mapout does not keep.
        # Only written when strainphlan: true, as these files are large.
        **({"sam": metaphlan_dir + "/{sample}.sam.bz2"} if run_strainphlan else {})
    conda:
        workflow.basedir + "/Workflow/envs/metaphlan.yaml"
    container:
        get_container("metaphlan")
    params:
        db_dir = metaphlanDB_dir,
        samout = lambda wildcards, output: f"-s {output.sam}" if run_strainphlan else ""
    threads: get_threads("metaphlan")
    log:
        log_dir + "/metaphlan/{sample}.log"
    resources:
        mem_mb = get_mem("metaphlan"),
        runtime = 720
    shell:
        """
        metaphlan {input.r1},{input.r2} \
            --input_type fastq \
            --nproc {threads} \
            --index "{METAPHLAN_INDEX}" \
            --db_dir {params.db_dir} \
            --mapout {output.bowtie} \
            {params.samout} \
            -o {output.profile} \
            -t rel_ab_w_read_stats 2> {log}
        """

rule metaphlan_abundance_table:
    input:
        profiles = expand(metaphlan_dir + "/{sample}_profile.txt", sample=SAMPLES)
    output:
        abundance = metaphlan_dir + "/table/abundance_all.txt",
        species = metaphlan_dir + "/table/abundance_species.txt"
    conda:
        workflow.basedir + "/Workflow/envs/metaphlan.yaml"
    container:
        get_container("metaphlan")
    priority: 45
    log:
        log_dir + "/metaphlan/merge_table.log"
    resources:
        mem_mb = get_mem("metaphlan_abundance_table"),
        runtime = 120
    shell:
        """
        # Create output directory if it doesn't exist
        mkdir -p {metaphlan_dir}/table

        # Merge all the tables into one
        merge_metaphlan_tables.py {input.profiles} > {output.abundance} 2> {log}
        
        # Extract header (line 2) and species rows
        sed -n '2p' {output.abundance} > {output.species}
        grep "s__" {output.abundance} >> {output.species} 2>> {log}
        """

rule metaphlan_count_table:
    input:
        profiles = expand(metaphlan_dir + "/{sample}_profile.txt", sample=SAMPLES)
    output:
        counts        = metaphlan_dir + "/table/counts_all.txt",
        species       = metaphlan_dir + "/table/counts_species.txt",
        library_sizes = metaphlan_dir + "/table/library_sizes.txt"
    priority: 45
    log:
        log_dir + "/metaphlan/merge_counts.log"
    resources:
        mem_mb = get_mem("metaphlan_count_table"),
        runtime = 120
    threads: 2
    script:
        workflow.basedir + "/Workflow/scripts/merge_metaphlan_counts.py"