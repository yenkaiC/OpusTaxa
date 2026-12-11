## Declare FastQC inputs, outputs and shellscript for Raw data
rule raw_qc:
    input:
        input_dir + "/{sample}_{read}_001.fastq.gz"
    output:
        raw_qc_dir + "/{sample}_{read}_001_fastqc.html",
        raw_qc_dir + "/{sample}_{read}_001_fastqc.zip"
    params:
        raw_qc_dir
    conda: 
        '../envs/fastqc.yaml'
    container:
        get_container("fastqc")
    threads: get_threads("fastqc")
    resources:
        mem_mb = get_mem("raw_qc"),
        runtime = 80
    priority: 50
    log: 
        log_dir + "/fastqc/raw/{sample}_{read}.log"
    shell:
        """
        mkdir -p $(dirname {log})
        fastqc --outdir {params} {input} > {log} 2>&1
        """

## Declare FastQC inputs, outputs and shellscript for FastP outputs
rule fastp_qc:
    input:
        trimmed_dir + "/{sample}_{read}_001.fastq.gz"
    output:
        fastp_qc_dir + "/{sample}_{read}_001_fastqc.html",
        fastp_qc_dir + "/{sample}_{read}_001_fastqc.zip"
    params:
        fastp_qc_dir
    conda: 
        '../envs/fastqc.yaml'
    container:
        get_container("fastqc")
    threads: get_threads("fastqc")
    resources:
        mem_mb = get_mem("fastp_qc"),
        runtime = 60
    priority: 50
    log: 
        log_dir + "/fastqc/fastp/{sample}_{read}.log"
    shell:
        """
        mkdir -p $(dirname {log})
        fastqc --outdir {params} {input} > {log} 2>&1
        """

## Declare FastQC inputs, outputs and shellscript for host-removed reads
## (NoHuman output, or custom depletion output with host_removal: custom)
rule nohuman_qc:
    input:
        host_removed_dir + "/{sample}_{read}_001.fastq.gz"
    output:
        host_qc_dir + "/{sample}_{read}_001_fastqc.html",
        host_qc_dir + "/{sample}_{read}_001_fastqc.zip"
    params:
        host_qc_dir
    conda: 
        '../envs/fastqc.yaml'
    container:
        get_container("fastqc")
    threads: get_threads("fastqc")
    priority: 50
    log:
        log_dir + "/fastqc/" + host_qc_name + "/{sample}_{read}.log"
    resources:
        mem_mb = get_mem("nohuman_qc"),
        runtime = 80
    shell:
        """
        mkdir -p $(dirname {log})
        fastqc --outdir {params} {input} > {log} 2>&1
        """

## MultiQC
# One report per read stage present in this run (READ_STAGES, set in initialise.smk):
# raw, fastp-trimmed and host-removed. Runs that start from kept reads have fewer.
MULTIQC_STAGES = {
    "raw":          (raw_qc_dir,     "raw_multiqc_report.html"),
    "trimmed":      (fastp_qc_dir,   "fastp_multiqc_report.html"),
    "host_removed": (host_qc_dir,    host_qc_name + "_multiqc_report.html"),
}
multiqc_reports = [multiqc_dir + "/" + MULTIQC_STAGES[st][1] for st in READ_STAGES]

if READ_STAGES:
    rule multi_qc:
        input:
            [expand(MULTIQC_STAGES[st][0] + "/{sample}_{read}_001_fastqc.zip",
                    sample=SAMPLES, read=["R1", "R2"]) for st in READ_STAGES]
        output:
            multiqc_reports
        priority: 45
        params:
            outdir = multiqc_dir,
            jobs = " ".join(f"{MULTIQC_STAGES[st][0]}:{MULTIQC_STAGES[st][1]}" for st in READ_STAGES)
        conda:
            '../envs/multiqc.yaml'
        container:
            get_container("multiqc")
        threads: 4
        log:
            log_dir + "/multiqc/multiqc.log"
        resources:
            mem_mb = get_mem("multi_qc"),
            runtime = 80
        shell:
            """
            mkdir -p $(dirname {log})
            : > {log}
            for job in {params.jobs}; do
                multiqc "${{job%%:*}}" -o {params.outdir} -n "${{job#*:}}" --force >> {log} 2>&1
            done
            """
