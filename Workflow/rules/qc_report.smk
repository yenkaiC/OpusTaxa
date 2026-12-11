## Per-sample QC report (PDF + TSV tables), written at the end of every run.
## Collects metrics from whichever modules are switched on and grades each
## sample PASS / WARN / FAIL. Modules that are not run are left out entirely.
##
## Outputs (qcReportDirectory, default Reports/QC_Report):
##   OpusTaxa_QC_report.pdf
##   qc_summary.tsv               sample, type, status, reasons
##   qc_per_sample_metrics.tsv    every metric, one row per sample
##   qc_batch_statistics.tsv      n, min, Q1, median, mean, Q3, max
##   qc_profiler_concordance.tsv  pairwise Bray-Curtis (2+ profilers)
##
## Limits and control settings: qc_report_settings in config.yaml.
## Included after provenance.smk, so every module's flags and paths are defined.

run_qc_report = str(config.get("qc_report", True)).lower() not in ("false", "0", "no")
qc_report_dir = config.get("qcReportDirectory", "Reports/QC_Report")
QC_REPORT_SETTINGS = config.get("qc_report_settings", {}) or {}


def _qc_report_sources():
    """{source: {sample: path}} for the modules switched on (FastQC: {sample: [R1, R2]})."""
    # Read stages: only those this run has (READ_STAGES; see start_from)
    src = {}
    if run_fastp:
        src["fastp_log"] = {s: f"{log_dir}/fastp/{s}.log" for s in SAMPLES}
    if "raw" in READ_STAGES:
        src["fastqc_raw"] = {s: [f"{raw_qc_dir}/{s}_R1_001_fastqc.zip",
                                 f"{raw_qc_dir}/{s}_R2_001_fastqc.zip"] for s in SAMPLES}
    if "trimmed" in READ_STAGES:
        src["fastqc_clean"] = {s: [f"{fastp_qc_dir}/{s}_R1_001_fastqc.zip",
                                   f"{fastp_qc_dir}/{s}_R2_001_fastqc.zip"] for s in SAMPLES}
    if "host_removed" in READ_STAGES:
        src["fastqc_host_removed"] = {s: [f"{host_qc_dir}/{s}_R1_001_fastqc.zip",
                                          f"{host_qc_dir}/{s}_R2_001_fastqc.zip"] for s in SAMPLES}
    if run_nohuman:
        src["nohuman_summary"] = {"_all": nohuman_dir + "/nohuman_summary.tsv"}
    if run_custom_depletion:
        src["custom_depletion_summary"] = {"_all": CUSTOM_DEPLETION_SUMMARY}
    if run_nonpareil:
        src["nonpareil"] = {"_all": nonpareil_report_dir + "/table/nonpareil_summary.tsv"}
    if run_singlem:
        src["singlem"] = {s: f"{singlem_dir}/{s}_profile.tsv" for s in SAMPLES}
        src["singlem_spf"] = {s: f"{singlem_dir}/{s}.spf.tsv" for s in SAMPLES}
    if run_metaphlan:
        src["metaphlan"] = {s: f"{metaphlan_dir}/{s}_profile.txt" for s in SAMPLES}
    if run_sylph:
        src["sylph"] = {s: f"{sylph_dir}/{s}_taxprof.tsv" for s in SAMPLES}
    if run_kraken2:
        src["kraken2_report"] = {s: f"{kraken2_dir}/{s}_report.txt" for s in SAMPLES}
        src["bracken"] = {s: f"{kraken2_dir}/{s}_bracken.txt" for s in SAMPLES}
    if run_metaspades or START_FROM == "assembly":
        src["assembly"] = {s: f"{metaspades_dir}/{s}/contigs.fasta" for s in SAMPLES}
    return src


QC_REPORT_SOURCES = _qc_report_sources()


def _qc_report_inputs(wildcards):
    files = [versions_file]
    for per_sample in QC_REPORT_SOURCES.values():
        for v in per_sample.values():
            files.extend(v if isinstance(v, list) else [v])
    if QC_REPORT_SETTINGS.get("sample_types"):
        files.append(QC_REPORT_SETTINGS["sample_types"])
    if run_custom_depletion:
        files.append(CUSTOM_DEPLETION_MANIFEST)
    return sorted(set(files))


rule qc_report:
    input:
        _qc_report_inputs
    output:
        pdf = qc_report_dir + "/OpusTaxa_QC_report.pdf",
        summary = qc_report_dir + "/qc_summary.tsv",
        metrics = qc_report_dir + "/qc_per_sample_metrics.tsv",
        batch = qc_report_dir + "/qc_batch_statistics.tsv",
        concordance = qc_report_dir + "/qc_profiler_concordance.tsv"
    params:
        sources = QC_REPORT_SOURCES,
        settings = QC_REPORT_SETTINGS,
        environmental = environmental,
        start_from = START_FROM,
        skip_dir = SKIP_dir,
        versions = versions_file,
        # Only present with host_removal: custom, so NoHuman runs are unchanged
        **({"custom_depletion": {"manifest": CUSTOM_DEPLETION_MANIFEST,
                                 "abs_threshold": DEACON_ABS,
                                 "rel_threshold": DEACON_REL,
                                 "keep_removed": CUSTOM_DEPLETION_KEEP_REMOVED}}
           if run_custom_depletion else {})
    conda:
        workflow.basedir + "/Workflow/envs/qc_report.yaml"
    container:
        get_container("qc_report")
    priority: 40
    threads: 1
    resources:
        mem_mb = get_mem("qc_report", 8000),
        runtime = 60
    log:
        log_dir + "/qc_report/qc_report.log"
    script:
        workflow.basedir + "/Workflow/scripts/qc_report.py"
