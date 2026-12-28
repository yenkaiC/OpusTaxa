## Declare Directories
# Databases
DB_dir = config['databaseDirectory']
nohumanDB_dir = DB_dir + "/nohuman/HPRC.r2/db"
metaphlanDB_dir = DB_dir + "/metaphlan"
singlemDB_dir = DB_dir + "/singlem"
humannDB_dir = DB_dir + "/humann"
kraken2DB_dir = DB_dir + "/kraken2"
cardDB_dir = DB_dir + "/card"
sylphDB_dir = DB_dir + "/sylph"
# File locations
input_dir = config.get('inputFastQDirectory', config['rawFastQDirectory']) # Use inputFastQDirectory if provided, otherwise fall back to rawFastQDirectory
clean_dir = config['trimmedFastQDirectory']
nohuman_dir = config['nohumanDirectory']
custom_depletion_dir = config.get('customDepletionDirectory', 'Data/CustomDepletion')
metaphlan_dir = config['metaphlanDirectory']
strainphlan_dir = config.get('strainphlanDirectory', 'Data/StrainPhlAn')
singlem_dir = config['singlemDirectory']
multiqc_dir = config['multiQCDirectory']
metaspades_dir = config['metaspadesDirectory']
mlp_dir = config['mlpDirectory']
humann_dir   = config['humannDirectory']
kraken2_dir = config['kraken2Directory']
rgi_dir = config['rgiDirectory']
antismash_dir = config['antismashDirectory']


prodigalgv_dir = config.get('prodigalGVDirectory', 'Data/ProdigalGV')
genomad_dir = config.get('genomadDirectory', 'Data/geNomad')
sylph_dir = config.get('sylphDirectory', 'Data/Sylph')


# Quality Control
qc_dir = config['qcOutputDirectory']
raw_qc_dir = qc_dir + "/Step_1_Raw"
fastp_qc_dir = qc_dir + "/Step_2_FastP"
nohuman_qc_dir = qc_dir + "/Step_3_NoHuman"
custom_depletion_qc_dir = qc_dir + "/Step_3_CustomDepletion"
# Log
log_dir = config['logDirectory']

# ── Starting point ────────────────────────────────────────────────────────────
# Runs normally start from raw reads. start_from lets a run start from reads or
# assemblies kept from an earlier run, so raw data need not be stored:
#   raw           raw FASTQs -> fastp -> NoHuman -> modules        (default)
#   trimmed       fastp-trimmed FASTQs -> NoHuman -> modules
#   host_removed  host-removed FASTQs -> modules
#   assembly      assembled contigs -> contig-based modules only
# See docs/starting_points.md.
# ──────────────────────────────────────────────────────────────────────────────
import os
START_STAGES = ("raw", "trimmed", "host_removed", "assembly")
START_FROM = str(config.get("start_from", "raw") or "raw").strip().lower().replace("-", "_")
START_FROM = {"fastp": "trimmed", "clean": "trimmed", "nohuman": "host_removed",
              "contigs": "assembly", "assemblies": "assembly"}.get(START_FROM, START_FROM)
if START_FROM not in START_STAGES:
    raise ValueError(f"start_from: '{config.get('start_from')}' is not recognised. "
                     f"Use one of: {', '.join(START_STAGES)}")

# Host removal: which tool removes unwanted reads after fastp.
#   nohuman (default)  NoHuman removes human reads. Skipped in environmental mode.
#   custom             Deacon removes reads matching a list the user chooses
#                      (human, mouse, phiX, own genomes or NCBI accessions).
#                      Runs in environmental mode too, because it is asked for
#                      explicitly. See docs/custom_depletion.md.
HOST_REMOVAL = str(config.get("host_removal", "nohuman")).strip().lower()
HOST_REMOVAL = {"deacon": "custom"}.get(HOST_REMOVAL, HOST_REMOVAL)
if HOST_REMOVAL not in ("nohuman", "custom"):
    raise ValueError(f"host_removal: '{config.get('host_removal')}' is not recognised. "
                     "Use 'nohuman' (default) or 'custom'.")

def _flag_on(key, default=False):
    return str(config.get(key, default)).lower() not in ("false", "0", "no")

def _switch_off(flags, reason):
    """Turn off flags that cannot run from this starting point, and say so."""
    switched = [f for f, default in flags if _flag_on(f, default)]
    for f, _ in flags:
        config[f] = False
    if switched:
        print(f"NOTE: start_from: {START_FROM} - switched off {', '.join(switched)} ({reason})")

# Environmental runs have no host-removal step, so their fastp reads are already
# analysis-ready and "host_removed" means the same as "trimmed".
if START_FROM == "host_removed" and _flag_on("environmental") and HOST_REMOVAL != "custom":
    print("NOTE: start_from: host_removed with environmental=true is treated as "
          "start_from: trimmed (environmental runs have no host-removal step)")
    START_FROM = "trimmed"

if START_FROM != "raw":
    _switch_off([("download_sra", False), ("test_mode", False)],
                "these only apply to runs that start from raw reads")
if START_FROM == "assembly":
    # Everything that needs reads. Defaults match the flag definitions below.
    _switch_off([("metaphlan", True), ("strainphlan", False), ("singlem", True),
                 ("kraken2", False), ("humann", False), ("mlp", False),
                 ("nonpareil", True), ("sylph", False), ("sylph_viral", False),
                 ("sylph_strain", False), ("metaspades", False)],
                "read-based; this run starts from assemblies")

# When no input folder is given, each starting point reads from the folder that
# stage writes to, so "keep Data/NoHuman, delete the rest" needs no other setting.
if START_FROM in ("trimmed", "host_removed") and \
        os.path.normpath(input_dir) == os.path.normpath(config['rawFastQDirectory']):
    input_dir = {"trimmed": clean_dir,
                 "host_removed": custom_depletion_dir if HOST_REMOVAL == "custom" else nohuman_dir}[START_FROM]
contigs_input_dir = (config.get("inputContigsDirectory") or "").strip() or metaspades_dir

# Flags
run_metaphlan = str(config.get("metaphlan", True)).lower() not in ("false", "0", "no")
run_strainphlan = str(config.get("strainphlan", False)).lower() not in ("false", "0", "no")
STRAINPHLAN_SPECIES = config.get("strainphlan_species", [])
run_singlem = str(config.get("singlem", True)).lower() not in ("false", "0", "no")
run_kraken2 = str(config.get("kraken2", False)).lower() not in ("false", "0", "no")
run_antismash = str(config.get("antismash", False)).lower() not in ("false", "0", "no")
download_sra = str(config.get("download_sra", False)).lower() not in ("false", "0", "no")
run_test = str(config.get("test_mode", False)).lower() not in ("false", "0", "no")
if run_test:
    input_dir = "Misc/Test/Raw_FastQ"
run_metaspades = str(config.get("metaspades", False)).lower() not in ("false", "0", "no")
run_mlp = str(config.get("mlp", False)).lower() not in ("false", "0", "no")
run_humann = str(config.get("humann", False)).lower() not in ("false", "0", "no")
run_rgi = str(config.get("rgi", True)).lower() not in ("false", "0", "no")
run_prodigalgv = str(config.get("prodigal_gv", False)).lower() not in ("false", "0", "no")
run_genomad = str(config.get("genomad", False)).lower() not in ("false", "0", "no")
run_sylph = str(config.get("sylph", False)).lower() not in ("false", "0", "no")
run_sylph_viral = str(config.get("sylph_viral", False)).lower() not in ("false", "0", "no")
# Environmental mode: host-free samples (soil, water, etc.). Host removal is
# skipped and every downstream rule reads the fastp-trimmed FASTQs instead.
environmental = str(config.get("environmental", False)).lower() not in ("false", "0", "no")

# Which preprocessing steps this run performs, and where each stage's reads are.
run_fastp = START_FROM == "raw"
run_nohuman = HOST_REMOVAL == "nohuman" and (not environmental) and START_FROM in ("raw", "trimmed")
run_custom_depletion = HOST_REMOVAL == "custom" and START_FROM in ("raw", "trimmed")
run_host_removal = run_nohuman or run_custom_depletion
# Trimmed reads: made by fastp, or the kept reads when starting from them.
trimmed_dir = input_dir if START_FROM == "trimmed" else clean_dir
# Host-removed reads: made by NoHuman or custom depletion, or the kept reads
# when starting from them.
host_removed_dir = (input_dir if START_FROM == "host_removed"
                    else custom_depletion_dir if HOST_REMOVAL == "custom" else nohuman_dir)
# FastQC folder and MultiQC report name for the host-removed stage
host_qc_dir = custom_depletion_qc_dir if HOST_REMOVAL == "custom" else nohuman_qc_dir
host_qc_name = "custom_depletion" if HOST_REMOVAL == "custom" else "nohuman"
# Read stages present in this run, in order. FastQC and MultiQC run on each.
READ_STAGES = {"raw":          ["raw", "trimmed"] + (["host_removed"] if run_host_removal else []),
               "trimmed":      ["trimmed"] + (["host_removed"] if run_host_removal else []),
               "host_removed": ["host_removed"],
               "assembly":     []}[START_FROM]
# Analysis-ready reads. All downstream rules take their FASTQs from here, so a new analysis rule needs no knowledge of which preprocessing mode is active.
reads_dir = host_removed_dir if (run_host_removal or START_FROM == "host_removed") else trimmed_dir

def get_param(tool, key, default=None):
    """Safely fetch a nested param from config with fallback."""
    return config.get("params", {}).get(tool, {}).get(key, default)


# ── Container / Conda toggle ─────────────────────────────────────────────────
# When use_containers is true in config, rules use Singularity .sif files
# instead of conda environments. This avoids conda corruption on Lustre
# filesystems (e.g. Pawsey Setonix /scratch).
#
# Config example:
#   use_containers: true
#   containers:
#     fastp: "/software/projects/<project>/<user>/containers/fastp.sif"
#     ...
#
# When use_containers is false (default), rules use conda as before.
# ──────────────────────────────────────────────────────────────────────────────
use_containers = str(config.get("use_containers", False)).lower() not in ("false", "0", "no")
CONTAINERS = config.get("containers", {})

def get_container(tool_name):
    """Return the container path for a tool if containers are enabled, else None."""
    if use_containers:
        return CONTAINERS.get(tool_name, None)
    return None

# Thread configuration
DEFAULT_THREADS = {
    "fastp": 10,
    "nohuman": 9,
    "deacon": 8,
    "nonpareil": 8,
    "fastqc": 4,
    "metaphlan": 10,
    "singlem": 12,
    "kraken2": 10,
    "humann": 12,
    "metaspades": 14,
    "rgi": 14,
    "antismash": 16,
    "prodigal_gv": 12,
    "genomad": 8
}

def get_threads(tool_name):
    """Get thread count from config or use default"""
    return config.get("threads", {}).get(tool_name, DEFAULT_THREADS.get(tool_name, 1))

## Memory configuration
DEFAULT_MEM_MB = {
    # QC and preprocessing
    "standardize_filenames": 4000,
    "SRA_downloader": 26000,
    "parallel_gzip": 26000,
    "fastp_trim": 32000,
    "raw_qc": 12000,
    "fastp_qc": 12000,
    "nohuman_qc": 12000,
    "multi_qc": 8000,
    "dl_noHuman_DB": 10000,
    "remove_human_reads": 32000,
    "nohuman_summary": 6000,
    "dl_deacon_index": 4000,
    "dl_depletion_genome": 8000,
    "deacon_index_build": 16000,
    "deacon_index_combine": 16000,
    "custom_depletion": 16000,
    "custom_depletion_summary": 2000,
    "nonpareil_run": 20000,
    "nonpareil_report": 16000,
    # Taxonomic profiling
    "dl_metaphlan_DB": 24000,
    "metaphlan": 50000,
    "metaphlan_abundance_table": 24000,
    "metaphlan_count_table": 22000,
    "strainphlan_sample2markers": 16000,
    "strainphlan_extract_markers": 8000,
    "strainphlan": 32000,
    "dl_singlem_DB": 10000,
    "singlem_profile": 40000,
    "singlem_extra": 38000,
    "singlem_merged_table": 10000,
    "singlem_merge_prokaryotic_fraction": 12000,
    "dl_kraken2_DB": 20000,
    "kraken2": 64000,
    "bracken": 16000,
    "combine_bracken_reports": 32000,
    "dl_sylph_DB": 30000,
    "dl_sylph_tax": 10000,
    "dl_sylph_viral_DB": 6000,
    "sylph_sketch": 33000,
    "sylph_sketch_viral": 48000,
    "sylph_profile": 33000,
    "sylph_profile_viral": 22000,
    "sylph_taxprof": 12000,
    "sylph_taxprof_viral": 12000,
    "sylph_merge": 20000,
    "sylph_merge_ani": 20000,
    "sylph_merge_viral": 20000,
    "dl_sylph_strain_DB": 8000,
    "sylph_strain_query": 64000,
    "sylph_strain_merge": 12000,
    # Assembly and downstream
    "metaspades": 180000,
    "prodigal_gv": 40000,
    "prodigal_gv_summary": 16000,
    "prodigal_gv_gene_table": 16000,
    "dl_card_DB": 16000,
    "rgi_contigs": 40000,
    "rgi_merge_tables": 10000,
    "antismash_download_databases": 16000,
    "filter_contigs": 24000,
    "antismash_contigs": 33000,
    "antismash_summary_table": 12000,
    "dl_genomad_db": 16000,
    "genomad": 32000,
    "genomad_summary_table": 20000,
    "dl_humann_chocophlan": 20000,
    "dl_humann_uniref": 20000,
    "dl_humann_utility": 6000,
    "humann": 64000,
    "humann_renorm_sample": 8000,
    "humann_merge_tables": 36000,
    "mlp": 16000,
}

def get_mem(rule_name, default=8000):
    """Memory in MB for a rule: config `memory:` first, then the default above."""
    return int(config.get("memory", {}).get(rule_name,
               DEFAULT_MEM_MB.get(rule_name, default)))

# Minimum MB of RAM per thread. Tools such as metaSPAdes become unstable when
# given many threads with too little memory, so threads are capped at
# mem_mb / mb_per_thread wherever a rule passes its memory key to get_threads().
# Set mb_per_thread: 0 in config.yaml to disable capping entirely.
MB_PER_THREAD = int(config.get("mb_per_thread", 4000))

def get_threads(tool_name, mem_key=None):
    """Thread count from config, optionally capped by the rule's memory.

    mem_key: the rule name whose memory budget limits the thread count.
             Omit it and no cap is applied.
    """
    requested = int(config.get("threads", {}).get(
        tool_name, DEFAULT_THREADS.get(tool_name, 1)))
    if mem_key and MB_PER_THREAD > 0:
        allowed = max(1, get_mem(mem_key) // MB_PER_THREAD)
        if requested > allowed:
            print(f"NOTE: {mem_key}: {requested} threads capped to {allowed} "
                  f"({get_mem(mem_key)} MB at {MB_PER_THREAD} MB/thread)")
            return allowed
    return requested

# Read SRA IDs if download_sra is enabled
import os
import re
import sys
SRA_IDS = []
if download_sra and os.path.exists("sra_id.txt"):
    with open("sra_id.txt", "r") as f:
        SRA_IDS = [line.strip() for line in f if line.strip()]

# ── SRA accession format check ───────────────────────────────────────────────
# Accessions are pasted into shell commands (fasterq-dump) and into the ENA
# lookup URL, so anything that is not a plain run accession stops the run here,
# before any command is built from it.
# ──────────────────────────────────────────────────────────────────────────────
_SRA_ID_RE = re.compile(r"^[DES]RR[0-9]+$")
_bad_sra = [(n, a) for n, a in enumerate(SRA_IDS, 1) if not _SRA_ID_RE.match(a)]
if _bad_sra:
    sys.exit(
        "ERROR: sra_id.txt contains entries that are not SRA/ENA/DDBJ run accessions.\n"
        "Each line must be one accession such as SRR15852922, ERR1234567 or DRR012345\n"
        "(upper case, no spaces or other characters):\n"
        + "\n".join(f"  line {n}: {a!r}" for n, a in _bad_sra)
    )

# ── SRA accession validation ─────────────────────────────────────────────────
# Accessions are checked against the ENA portal API before the workflow is built,
# so that runs that do not exist or are not paired-end are skipped with a report
# instead of failing the whole pipeline. Lookups are cached between runs.
# Disable with --config sra_validate=false (every accession is then attempted).
# ──────────────────────────────────────────────────────────────────────────────
sra_validate = str(config.get("sra_validate", True)).lower() not in ("false", "0", "no")
SRA_SKIP_REPORT = log_dir + "/sra/sra_skipped.tsv"
_SRA_CACHE = log_dir + "/sra/sra_validation.tsv"

def _ena_run_layout(accession, timeout=20):
    """Look up one run accession at ENA.

    Returns (status, detail) where status is 'paired', 'single', 'missing' or
    'unknown'. 'unknown' means the lookup itself failed (no network, API change)
    and the accession is given the benefit of the doubt.
    """
    import urllib.request, urllib.error
    url = ("https://www.ebi.ac.uk/ena/portal/api/filereport"
           f"?accession={accession}&result=read_run"
           "&fields=run_accession,library_layout,fastq_ftp&format=tsv")
    try:
        with urllib.request.urlopen(url, timeout=timeout) as handle:
            rows = [r for r in handle.read().decode().splitlines() if r.strip()]
    except urllib.error.HTTPError as err:
        if err.code in (400, 404):
            return "missing", f"ENA returned HTTP {err.code} (accession not resolvable)"
        return "unknown", f"lookup failed: HTTP {err.code}"
    except Exception as err:
        return "unknown", f"lookup failed: {err}"
    if len(rows) < 2:
        return "missing", "no run found in ENA/SRA"
    fields = rows[1].split("\t")
    layout = (fields[1] if len(fields) > 1 else "").strip().upper()
    files = [f for f in (fields[2] if len(fields) > 2 else "").split(";") if f.strip()]
    if layout == "PAIRED" and len(files) > 2:
        return "single", f"{len(files)} fastq files listed (technical/barcode reads?)"
    if layout == "PAIRED":
        return "paired", "PAIRED"
    if layout:
        return "single", f"{layout} (OpusTaxa requires paired-end)"
    return "unknown", "no library_layout reported"

def validate_sra_ids(accessions):
    """Return (usable, skipped) accession lists, caching lookups on disk."""
    os.makedirs(os.path.dirname(_SRA_CACHE), exist_ok=True)
    cache = {}
    if os.path.exists(_SRA_CACHE):
        with open(_SRA_CACHE) as handle:
            for line in handle:
                parts = line.rstrip("\n").split("\t")
                if len(parts) >= 2 and parts[1] in ("paired", "single", "missing"):
                    cache[parts[0]] = (parts[1], parts[2] if len(parts) > 2 else "")

    usable, skipped, fresh = [], [], []
    for accession in accessions:
        status, detail = cache.get(accession, (None, None))
        if status is None:
            status, detail = _ena_run_layout(accession)
            if status != "unknown":          # only cache definite answers
                fresh.append((accession, status, detail))
        if status in ("paired", "unknown"):
            usable.append(accession)
        else:
            skipped.append((accession, status, detail))

    if fresh:
        with open(_SRA_CACHE, "a") as handle:
            for row in fresh:
                handle.write("\t".join(row) + "\n")

    with open(SRA_SKIP_REPORT, "w") as handle:
        handle.write("accession\tstatus\tdetail\n")
        for row in skipped:
            handle.write("\t".join(row) + "\n")

    return usable, skipped

if download_sra and SRA_IDS and sra_validate:
    SRA_IDS, _sra_skipped = validate_sra_ids(SRA_IDS)
    if _sra_skipped:
        print(f"WARNING: skipping {len(_sra_skipped)} SRA accession(s) "
              f"- see {SRA_SKIP_REPORT}")
        for accession, status, detail in _sra_skipped:
            print(f"  {accession}: {status} - {detail}")
    if _sra_skipped and not SRA_IDS:
        print("WARNING: every SRA accession was skipped. If that looks wrong, the "
              "ENA query may be failing - rerun with --config sra_validate=false")

# ── Flexible FASTQ sample detection ──────────────────────────────────────────
# Detects paired-end FASTQ files regardless of naming convention and creates
# symlinks to the internal standard: {sample}_R1_001.fastq.gz / _R2_001.fastq.gz
#
# Supported naming patterns (R1 shown, R2 analogous):
#   Illumina bcl2fastq:  {sample}_S1_L001_R1_001.fastq.gz
#   Illumina (no lane):  {sample}_S1_R1_001.fastq.gz
#   Standard:            {sample}_R1_001.fastq.gz
#   Simple paired:       {sample}_R1.fastq.gz
#   SRA / ENA:           {sample}_1.fastq.gz
#   Dot-separated:       {sample}.R1.fastq.gz  /  {sample}.1.fastq.gz
#
# Also accepts .fq.gz extension alongside .fastq.gz.
# ──────────────────────────────────────────────────────────────────────────────

import re
from pathlib import Path

# Each tuple: (compiled_regex, pattern_type, needs_standardisation)
# needs_standardisation = False means the file already matches {sample}_R1_001.fastq.gz
_R1_PATTERNS = [
    # Illumina full:  sample_S1_L001_R1_001.fastq.gz  →  sample_S1_L001 as sample name
    (re.compile(r'^(.+?_S\d+_L\d+)_R1_001\.(?:fastq|fq)\.gz$'), 'illumina_full', False),
    # Illumina no-lane: sample_S1_R1_001.fastq.gz  →  sample_S1 as sample name
    (re.compile(r'^(.+?_S\d+)_R1_001\.(?:fastq|fq)\.gz$'), 'illumina_nolane', False),
    # Standard: sample_R1_001.fastq.gz  →  already standard
    (re.compile(r'^(.+?)_R1_001\.fastq\.gz$'), 'standard', False),
    # Standard with .fq.gz: sample_R1_001.fq.gz  →  needs symlink to .fastq.gz
    (re.compile(r'^(.+?)_R1_001\.fq\.gz$'), 'standard_fq', True),
    # Simple: sample_R1.fastq.gz
    (re.compile(r'^(.+?)_R1\.(?:fastq|fq)\.gz$'), 'simple', True),
    # SRA: sample_1.fastq.gz
    (re.compile(r'^(.+?)_1\.(?:fastq|fq)\.gz$'), 'sra', True),
    # Dot-separated R1: sample.R1.fastq.gz
    (re.compile(r'^(.+?)\.R1\.(?:fastq|fq)\.gz$'), 'dot_R1', True),
    # Dot-separated 1: sample.1.fastq.gz
    (re.compile(r'^(.+?)\.1\.(?:fastq|fq)\.gz$'), 'dot_1', True),
]

def _r2_filename(r1_filename, pattern_type):
    """Given an R1 filename and its pattern type, return the expected R2 filename."""
    replacements = {
        'illumina_full':  ('_R1_001.', '_R2_001.'),
        'illumina_nolane': ('_R1_001.', '_R2_001.'),
        'standard':       ('_R1_001.', '_R2_001.'),
        'standard_fq':    ('_R1_001.', '_R2_001.'),
        'simple':         ('_R1.', '_R2.'),
        'sra':            ('_1.', '_2.'),
        'dot_R1':         ('.R1.', '.R2.'),
        'dot_1':          ('.1.', '.2.'),
    }
    old, new = replacements[pattern_type]
    return r1_filename.replace(old, new, 1)

def detect_samples(directory):
    """Scan directory for paired-end FASTQ files.

    Returns:
        dict: {sample_name: (r1_path, r2_path, needs_standardisation)}
    """
    detected = {}
    if not os.path.isdir(directory):
        return detected
    for fname in sorted(os.listdir(directory)):
        fpath = os.path.join(directory, fname)
        if not os.path.isfile(fpath) and not os.path.islink(fpath):
            continue
        for pattern, ptype, needs_std in _R1_PATTERNS:
            m = pattern.match(fname)
            if m:
                sample = m.group(1)
                r2_fname = _r2_filename(fname, ptype)
                r2_path = os.path.join(directory, r2_fname)
                if os.path.exists(r2_path):
                    if sample not in detected:
                        detected[sample] = (fpath, r2_path, needs_std)
                break
    return detected

# ── Assembly detection (start_from: assembly) ───────────────────────────────
# Accepts, in contigs_input_dir (gzipped copies of any of these too):
#   metaSPAdes:  {sample}/contigs.fasta  (+ {sample}/scaffolds.fasta)
#   MEGAHIT:     {sample}/final.contigs.fa
#   one file per sample:  {sample}.fasta / .fa / .fna
#                         ({sample}_contigs.fa and {sample}_scaffolds.fa pair up)
# ──────────────────────────────────────────────────────────────────────────────
_FASTA_EXT = re.compile(r'\.(?:fasta|fa|fna)(?:\.gz)?$')
_ASM_SUFFIX = re.compile(r'[._-](contigs|scaffolds|assembly)$')

def detect_assemblies(directory):
    """Return {sample: {"contigs": path, "scaffolds": path or None}}."""
    found = {}
    if not os.path.isdir(directory):
        return found
    def pick(folder, names):
        for n in names:
            for ext in ("", ".gz"):
                p = os.path.join(folder, n + ext)
                if os.path.isfile(p):
                    return p
        return None
    for name in sorted(os.listdir(directory)):
        path = os.path.join(directory, name)
        if os.path.isdir(path):
            contigs = pick(path, ["contigs.fasta", "final.contigs.fa", "contigs.fa", "contigs.fna"])
            scaffolds = pick(path, ["scaffolds.fasta", "scaffolds.fa", "scaffolds.fna"])
            if contigs or scaffolds:
                found[name] = {"contigs": contigs or scaffolds, "scaffolds": scaffolds}
        elif os.path.isfile(path) and _FASTA_EXT.search(name):
            stem = _FASTA_EXT.sub("", name)
            m = _ASM_SUFFIX.search(stem)
            kind = m.group(1) if m else "contigs"
            sample = _ASM_SUFFIX.sub("", stem)
            entry = found.setdefault(sample, {"contigs": None, "scaffolds": None})
            if kind == "scaffolds":
                entry["scaffolds"] = path
            elif entry["contigs"] is None:
                entry["contigs"] = path
    for entry in found.values():
        if entry["contigs"] is None:
            entry["contigs"] = entry["scaffolds"]
    return found

ASSEMBLIES = {}
if START_FROM == "assembly":
    ASSEMBLIES = detect_assemblies(contigs_input_dir)
    if ASSEMBLIES:
        print(f"Detected {len(ASSEMBLIES)} assembly(ies) in {contigs_input_dir}/:")
        for s in sorted(ASSEMBLIES):
            a = ASSEMBLIES[s]
            extra = "" if a["scaffolds"] else "  (no scaffolds: contigs used for both)"
            print(f"  {s}  ←  {os.path.relpath(a['contigs'], contigs_input_dir)}{extra}")
    else:
        print(f"WARNING: start_from: assembly, but no assemblies were found in "
              f"{contigs_input_dir}/. Set inputContigsDirectory, see docs/starting_points.md")

_detected = detect_samples(input_dir) if START_FROM != "assembly" else {}

# Add SRA samples to _detected
if download_sra and SRA_IDS:
    for sra_id in SRA_IDS:
        if sra_id not in _detected:
            r1 = os.path.join(input_dir, f"{sra_id}_1.fastq.gz")
            r2 = os.path.join(input_dir, f"{sra_id}_2.fastq.gz")
            _detected[sra_id] = (r1, r2, True)

SAMPLES = sorted(set(list(_detected.keys()) + list(ASSEMBLIES.keys())))

# ── Sample name check ────────────────────────────────────────────────────────
# Sample names come from file names and end up unquoted in shell commands and
# output paths. Letters, digits, ".", "_" and "-" are safe everywhere; anything
# else (spaces, brackets, quotes, ";", "$", "&", ...) stops the run here.
# ──────────────────────────────────────────────────────────────────────────────
_SAMPLE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
_bad_samples = [s for s in SAMPLES if not _SAMPLE_RE.match(s)]
if _bad_samples:
    def _source(sample):
        if sample in _detected:
            return _detected[sample][0]
        entry = ASSEMBLIES.get(sample, {})
        return entry.get("contigs") or "?"
    sys.exit(
        "ERROR: these sample names contain characters OpusTaxa cannot use safely.\n"
        "Rename the files so the sample name has only letters, digits, '.', '_' and '-'\n"
        "and starts with a letter or digit:\n"
        + "\n".join(f"  {s!r}  (from {_source(s)})" for s in _bad_samples)
    )
#SAMPLES = sorted(set(list(_detected.keys()) + SRA_IDS))

# Samples that need symlinks vs those already in standard naming
_samples_need_symlink = {s: (r1, r2) for s, (r1, r2, needs_std) in _detected.items() if needs_std}
_samples_already_standard = {s for s, (_, _, needs_std) in _detected.items() if not needs_std}

# Print detected samples for debugging
if _detected:
    print(f"Detected {len(_detected)} sample(s) in {input_dir}/:")
    for s in sorted(_detected.keys()):
        r1 = os.path.basename(_detected[s][0])
        tag = "" if _detected[s][2] else " (standard)"
        if s in SRA_IDS:
            tag = " (SRA)"
        print(f"  {s}  ←  {r1}{tag}")

if not SAMPLES and START_FROM != "assembly":
    print(f"WARNING: No samples detected in {input_dir}/ and no SRA IDs provided.")
    if START_FROM != "raw":
        print(f"         start_from: {START_FROM} reads from {input_dir}/ unless "
              f"inputFastQDirectory is set. See docs/starting_points.md")
if START_FROM != "raw":
    _where = contigs_input_dir if START_FROM == "assembly" else input_dir
    print(f"Starting from: {START_FROM} ({_where})")

## Rule to standardize filenames via symlink
# Only runs for files that don't already match {sample}_R1_001.fastq.gz
# Creates symlinks so downstream rules use the standard naming convention.
# Original files are never modified.
_symlink_constraint = "|".join(re.escape(s) for s in _samples_need_symlink) if _samples_need_symlink else "IMPOSSIBLE_MATCH_PLACEHOLDER"

rule standardize_filenames:
    input:
        r1 = lambda wc: _samples_need_symlink[wc.sample][0],
        r2 = lambda wc: _samples_need_symlink[wc.sample][1],
    output:
        r1 = input_dir + "/{sample}_R1_001.fastq.gz",
        r2 = input_dir + "/{sample}_R2_001.fastq.gz"
    log:
        log_dir + "/file_rename/{sample}.log"
    wildcard_constraints:
        sample = _symlink_constraint
    resources:
        mem_mb = get_mem("standardize_filenames"),
        runtime = 60
    shell:
        """
        ln -sf $(readlink -f {input.r1}) {output.r1}
        ln -sf $(readlink -f {input.r2}) {output.r2}
        echo "Symlinked {input.r1} → {output.r1}" > {log}
        echo "Symlinked {input.r2} → {output.r2}" >> {log}
        """

## ---------------------------------------------------------------------------
## Guards for empty samples (negative controls, shallow sequencing)
## ---------------------------------------------------------------------------
## Shell helpers shared by every rule that has to cope with a sample holding
## no data. Rules source it with:   source {GUARDS} {SKIP_dir}
GUARDS = workflow.basedir + "/Workflow/scripts/guards.sh"

## Where guards drop their one-line "this was skipped" markers.
SKIP_dir = config.get("skipReportDirectory", "Reports/Skipped")


def get_min_reads(tool, default):
    """Minimum reads/records below which `tool` is skipped for a sample."""
    return int(get_param(tool, "min_reads", default))


def collate_skips():
    """Gather the per-sample skip markers into one table at the end of a run."""
    import glob

    markers = sorted(glob.glob(os.path.join(SKIP_dir, "*.tsv")))
    summary = os.path.join(SKIP_dir, "skipped_samples.tsv")
    markers = [m for m in markers if os.path.abspath(m) != os.path.abspath(summary)]
    if not markers:
        return
    with open(summary, "w") as out:
        out.write("tool\tsample\treason\n")
        for marker in markers:
            with open(marker) as handle:
                out.write(handle.read())
    print(
        f"{len(markers)} sample/tool combination(s) were skipped for lack of data; "
        f"see {summary}"
    )