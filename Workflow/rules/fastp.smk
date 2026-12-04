## Declare FastP inputs, outputs and shellscript
rule fastp_trim:
    input: 
        r1 = input_dir + "/{sample}_R1_001.fastq.gz",
        r2 = input_dir + "/{sample}_R2_001.fastq.gz"
    output: 
        r1 = clean_dir + "/{sample}_R1_001.fastq.gz",
        r2 = clean_dir + "/{sample}_R2_001.fastq.gz"
    conda: 
        '../envs/fastp.yaml'
    container:
        get_container("fastp")
    threads: get_threads("fastp")
    resources:
        mem_mb = get_mem("fastp_trim"), #32GB
        runtime = 480 # 8 hours
    priority: 50
    params:
        min_len = get_param("fastp", "length_required", 25)
    log:
        log_dir + "/fastp/{sample}.log"
    shell:
        """
        fastp -i {input.r1} -I {input.r2} \
            -o {output.r1} -O {output.r2} \
            -w {threads} \
            --length_required {params.min_len} 2> {log}
        """