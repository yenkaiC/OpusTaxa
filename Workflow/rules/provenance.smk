## Provenance record: OpusTaxa version, tool versions, database versions.
## Included last in the Snakefile so the database-name constants defined in the
## other rule files (METAPHLAN_INDEX, SINGLEM_METAPACKAGE, SYLPH_DB_NAME ...)
## are already in scope.

versions_file = config.get("versionsFile", "Data/opustaxa_versions.txt")

try:
    from snakemake import __version__ as SNAKEMAKE_VERSION
except ImportError:
    SNAKEMAKE_VERSION = "unknown"


def provenance_db_inputs(wildcards=None):
    """Databases the run needs, so versions are read after they are installed."""
    needed = []
    if run_nohuman:
        needed.append(nohumanDB_dir + "/taxo.k2d")
    if run_custom_depletion:
        needed.append(CUSTOM_DEPLETION_MANIFEST)
    if run_metaphlan or run_strainphlan or run_humann:
        needed.append(metaphlanDB_dir + "/.download_complete")
    if run_singlem:
        needed.append(singlemDB_dir + "/" + SINGLEM_METAPACKAGE)
    if run_kraken2:
        needed.append(kraken2DB_dir + "/.download_complete")
    if run_humann:
        needed += [
            humannDB_dir + "/.chocophlan_download_complete",
            humannDB_dir + "/.uniref_download_complete",
            humannDB_dir + "/.utility_mapping_download_complete",
        ]
    if run_rgi:
        needed.append(DB_dir + "/card/.download_complete")
    if run_antismash:
        needed.append(DB_dir + "/antismash/.databases_downloaded")
    if run_genomad:
        needed.append(DB_dir + "/genomad/.download_complete")
    if run_sylph:
        needed += [sylphDB_dir + "/" + SYLPH_DB_NAME,
                   sylphDB_dir + "/.sylph_tax_downloaded"]
    if run_sylph_viral:
        needed.append(sylphDB_dir + "/" + SYLPH_VIRAL_DB_NAME)
    return needed


rule write_provenance:
    input:
        provenance_db_inputs
    output:
        versions = versions_file
    params:
        repo       = workflow.basedir,
        db_dir     = DB_dir,
        containers = CONTAINERS,
        samples    = SAMPLES,
        deployment = ("containers (Singularity/Apptainer)" if use_containers
                      else "conda (Workflow/envs)"),
        enabled = {
            "fastp": run_fastp,
            "fastqc": bool(READ_STAGES),
            "nohuman": run_nohuman,
            **({"custom_depletion": True} if run_custom_depletion else {}),
            "download_sra": download_sra,
            "nonpareil": run_nonpareil,
            "metaphlan": run_metaphlan,
            "strainphlan": run_strainphlan,
            "singlem": run_singlem,
            "kraken2": run_kraken2,
            "sylph": run_sylph,
            "sylph_viral": run_sylph_viral,
            "metaspades": run_metaspades,
            "humann": run_humann,
            "rgi": run_rgi,
            "antismash": run_antismash,
            "prodigal_gv": run_prodigalgv,
            "genomad": run_genomad,
            "mlp": run_mlp,
        },
        declared = {
            "nohuman":   "HPRC.r2",
            "metaphlan": METAPHLAN_INDEX,
            "singlem":   SINGLEM_METAPACKAGE,
            "kraken2":   "k2_pluspf_16_GB_20251015",
            "humann":    "chocophlan v201901_v31 / uniref90 v201901b / mapping v201901b",
            "card":      "latest (CARD publishes no versioned URL)",
            "antismash": "bundled with the antiSMASH release above",
            "genomad":   "latest at time of download",
            "sylph":     SYLPH_DB_NAME + " + " + SYLPH_TAX_NAME,
            "custom_depletion": CUSTOM_DEPLETION_MANIFEST if run_custom_depletion else "",
        },
        settings = {
            "snakemake_version": SNAKEMAKE_VERSION,
            "start from":        START_FROM,
            "input directory":   contigs_input_dir if START_FROM == "assembly" else input_dir,
            "reads analysed":    reads_dir if READ_STAGES else "none (started from assemblies)",
            "environmental mode": environmental,
            **({"host removal": "custom depletion with Deacon ("
                                + ", ".join(c["item"] for c in CUSTOM_DEPLETION_COMPONENTS) + ")"}
               if run_custom_depletion else {}),
            "SRA download":      download_sra,
            "MetaPhlAn index":   METAPHLAN_INDEX,
        },
    log:
        log_dir + "/provenance.log"
    resources:
        mem_mb = get_mem("write_provenance", 2000),
        runtime = 10
    threads: 1
    script:
        workflow.basedir + "/Workflow/scripts/write_provenance.py"
