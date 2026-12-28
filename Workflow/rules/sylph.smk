## Sylph - ultrafast taxonomic profiling via abundance-corrected minhash
## Runs on analysis-ready reads (NoHuman output, or fastp output in environmental mode)
## Uses the pre-built GTDB-R232 database + sylph-tax for taxonomic labels

sylph_dir = config.get('sylphDirectory', 'Data/Sylph')
sylphDB_dir = DB_dir + "/sylph"
run_sylph = str(config.get("sylph", False)).lower() not in ("false", "0", "no")

# Database filename (GTDB-R220, c200). Override in config if using another db.
SYLPH_DB_NAME = config.get("sylph_db_name", "gtdb-r232-c200-dbv1.syldb")
SYLPH_DB_URL  = config.get("sylph_db_url",
                           "https://box.ywyu.net/sylph-stuff/gtdb-r232-c200-dbv1.syldb")
# The sylph maintainers mirror every pre-built database on Google Cloud. It costs
# them more, so it is only tried when the primary host fails.
SYLPH_MIRROR_BASE = config.get("sylph_mirror_base", "https://storage.googleapis.com/sylph-stuff/")


def sylph_urls(url, name):
    """Primary URL, plus the Google Cloud mirror for official sylph-stuff databases."""
    urls = [url]
    if "/sylph-stuff/" in url and SYLPH_MIRROR_BASE:
        urls.append(SYLPH_MIRROR_BASE.rstrip("/") + "/" + name)
    return " ".join(urls)
# sylph-tax metadata name for taxonomic integration (matches the db above)
SYLPH_TAX_NAME = config.get("sylph_tax_name", "GTDB_r232")


## Download the pre-built sylph database
rule dl_sylph_DB:
    output:
        db = sylphDB_dir + "/" + SYLPH_DB_NAME
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    params:
        db_dir = sylphDB_dir,
        urls = sylph_urls(SYLPH_DB_URL, SYLPH_DB_NAME)
    resources:
        mem_mb = get_mem("dl_sylph_DB"),
        runtime = 880,
        db_download = 1
    threads: 4
    log:
        log_dir + "/sylph/database_dl.log"
    shell:
        """
        mkdir -p {params.db_dir}
        mkdir -p $(dirname {log})
        # -s, not -f: an empty file left by an interrupted download must not count
        if [ -s "{output.db}" ]; then
            echo "Sylph database already exists, skipping download" > {log}
            exit 0
        fi
        : > {log}
        for url in {params.urls}; do
            echo "Downloading $url" >> {log}
            # Download to .part and rename only on success, so a failed or
            # killed download never leaves a file that looks complete
            if wget --tries=3 --timeout=60 -O {output.db}.part "$url" 2>> {log}; then
                mv {output.db}.part {output.db}
                exit 0
            fi
            rm -f {output.db}.part
            echo "Failed: $url" >> {log}
        done
        echo "ERROR: could not download the Sylph database from: {params.urls}" >> {log}
        exit 1
        """


## Download sylph-tax taxonomy metadata (for taxonomic labelling)
rule dl_sylph_tax:
    output:
        checkpoint = sylphDB_dir + "/.sylph_tax_downloaded"
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    params:
        tax_dir = sylphDB_dir + "/sylph-tax"
    resources:
        mem_mb = get_mem("dl_sylph_tax"),
        runtime = 200,
        db_download = 1
    threads: 2
    log:
        log_dir + "/sylph/sylph_tax_dl.log"
    shell:
        """
        mkdir -p {params.tax_dir}
        mkdir -p $(dirname {log})
        sylph-tax download --download-to {params.tax_dir} > {log} 2>&1
        touch {output.checkpoint}
        """


## Sketch reads (per sample). Sketching is separated so profiling is fast and
## can be re-run against different databases without re-reading FASTQs.
rule sylph_sketch:
    input:
        r1 = reads_dir + "/{sample}_R1_001.fastq.gz",
        r2 = reads_dir + "/{sample}_R2_001.fastq.gz"
    output:
        sketch = sylph_dir + "/sketches/{sample}.paired.sylsp"
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    params:
        outdir = sylph_dir + "/sketches"
    threads: get_threads("sylph")
    resources:
        mem_mb = get_mem("sylph_sketch"),
        runtime = 300
    log:
        log_dir + "/sylph/{sample}_sketch.log"
    shell:
        """
        mkdir -p {params.outdir}
        mkdir -p $(dirname {log})
        sylph sketch \
            -1 {input.r1} -2 {input.r2} \
            -t {threads} \
            -d {params.outdir} \
            -S {wildcards.sample} 2> {log}
        """


## Profile a sample against the database
rule sylph_profile:
    input:
        sketch = sylph_dir + "/sketches/{sample}.paired.sylsp",
        db = ancient(sylphDB_dir + "/" + SYLPH_DB_NAME)
    output:
        profile = sylph_dir + "/{sample}_profile.tsv"
    wildcard_constraints:
        sample = r"[^/]+"          # no slashes — prevents matching viral/... paths
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    threads: get_threads("sylph")
    resources:
        mem_mb = get_mem("sylph_profile"),
        runtime = 360
    log:
        log_dir + "/sylph/{sample}_profile.log"
    shell:
        """
        mkdir -p $(dirname {output.profile})
        mkdir -p $(dirname {log})
        sylph profile \
            {input.db} \
            {input.sketch} \
            -t {threads} \
            -o {output.profile} 2> {log}
        """


## Add taxonomic labels to the profile using sylph-tax
rule sylph_taxprof:
    input:
        profile = sylph_dir + "/{sample}_profile.tsv",
        tax = ancient(sylphDB_dir + "/.sylph_tax_downloaded")
    output:
        taxprof = sylph_dir + "/{sample}_taxprof.tsv"
    wildcard_constraints:
        sample = r"[^/]+"          # no slashes — prevents matching viral/... paths
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    params:
        tax_name = SYLPH_TAX_NAME,
        prefix = sylph_dir + "/{sample}_taxprof",
        tax_dir = sylphDB_dir + "/sylph-tax"
    resources:
        mem_mb = get_mem("sylph_taxprof"),
        runtime = 120
    threads: 2
    log:
        log_dir + "/sylph/{sample}_taxprof.log"
    shell:
        """
        mkdir -p $(dirname {output.taxprof})
        mkdir -p $(dirname {log})
        rm -f {params.prefix}*.sylphmpa

        sylph-tax \
            --taxonomy-dir {params.tax_dir} \
            taxprof \
            {input.profile} \
            -t {params.tax_name} \
            -o {params.prefix} > {log} 2>&1

        # sylph-tax appends a suffix; normalise to the expected output name
        if [ ! -f "{output.taxprof}" ]; then
            produced=$(ls {params.prefix}*.sylphmpa 2>/dev/null | head -1 || true)
            if [ -n "$produced" ]; then
                mv "$produced" {output.taxprof}
            else
                echo "# No taxa annotated for this sample" > {output.taxprof}
                echo "sylph-tax produced no .sylphmpa output; wrote placeholder" >> {log}
            fi
        fi
        """


## Merge all taxonomic profiles into one table
rule sylph_merge:
    input:
        taxprofs = expand(sylph_dir + "/{sample}_taxprof.tsv", sample=SAMPLES)
    output:
        merged = sylph_dir + "/table/sylph_merged_abundance.tsv"
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    resources:
        mem_mb = get_mem("sylph_merge"),
        runtime = 60
    threads: 2
    log:
        log_dir + "/sylph/merge.log"
    shell:
        """
        source {GUARDS} {SKIP_dir}
        
        mkdir -p $(dirname {output.merged})
        mkdir -p $(dirname {log})

        real_files=$(sylphmpa_real {input.taxprofs})
        if [ -n "$real_files" ]; then
            sylph-tax merge $real_files --column relative_abundance -o {output.merged} > {log} 2>&1
        else
            echo "# No taxa in any sample - nothing to merge" > {output.merged}
            echo "No usable .sylphmpa files; wrote an empty table" > {log}
        fi
        """

## Merge all taxonomic profiles into an ANI table
rule sylph_merge_ani:
    input:
        taxprofs = expand(sylph_dir + "/{sample}_taxprof.tsv", sample=SAMPLES)
    output:
        merged = sylph_dir + "/table/sylph_merged_ani.tsv"
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    wildcard_constraints:
        sample = r"[^/]+"
    resources:
        mem_mb = get_mem("sylph_merge_ani"),
        runtime = 60
    threads: 4
    log:
        log_dir + "/sylph/merge_ani.log"
    shell:
        """
        source {GUARDS} {SKIP_dir}

        mkdir -p $(dirname {output.merged})
        mkdir -p $(dirname {log})

        real_files=$(sylphmpa_real {input.taxprofs})
        if [ -n "$real_files" ]; then
            sylph-tax merge $real_files --column ANI -o {output.merged} > {log} 2>&1
        else
            echo "# No taxa in any sample - nothing to merge" > {output.merged}
            echo "No usable .sylphmpa files; wrote an empty table" > {log}
        fi
        """

## Viral Sylph

SYLPH_VIRAL_DB_NAME = config.get("sylph_viral_db_name", "uhgv_c100_dbv1.syldb")
SYLPH_VIRAL_DB_URL  = config.get("sylph_viral_db_url",
                                 "https://box.ywyu.net/sylph-stuff/uhgv_c100_dbv1.syldb")
SYLPH_VIRAL_C       = config.get("sylph_viral_c", 100)
SYLPH_VIRAL_TAX_NAME = config.get("sylph_viral_tax_name", "UHGV")


## Download the UHGV viral database
rule dl_sylph_viral_DB:
    output:
        db = sylphDB_dir + "/" + SYLPH_VIRAL_DB_NAME
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    params:
        db_dir = sylphDB_dir,
        urls = sylph_urls(SYLPH_VIRAL_DB_URL, SYLPH_VIRAL_DB_NAME)
    resources:
        mem_mb = get_mem("dl_sylph_viral_DB"),
        runtime = 200,
        db_download = 1
    threads: 4
    log:
        log_dir + "/sylph/viral_database_dl.log"
    shell:
        """
        mkdir -p {params.db_dir}
        mkdir -p $(dirname {log})
        # -s, not -f: an empty file left by an interrupted download must not count
        if [ -s "{output.db}" ]; then
            echo "Sylph viral database already exists, skipping download" > {log}
            exit 0
        fi
        : > {log}
        for url in {params.urls}; do
            echo "Downloading $url" >> {log}
            # Download to .part and rename only on success, so a failed or
            # killed download never leaves a file that looks complete
            if wget --tries=3 --timeout=60 -O {output.db}.part "$url" 2>> {log}; then
                mv {output.db}.part {output.db}
                exit 0
            fi
            rm -f {output.db}.part
            echo "Failed: $url" >> {log}
        done
        echo "ERROR: could not download the Sylph viral database from: {params.urls}" >> {log}
        exit 1
        """

## Viral sketches must be at the database's -c (100), not the default 200.
rule sylph_sketch_viral:
    input:
        r1 = reads_dir + "/{sample}_R1_001.fastq.gz",
        r2 = reads_dir + "/{sample}_R2_001.fastq.gz"
    output:
        sketch = sylph_dir + "/sketches_viral/{sample}.paired.sylsp"
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    params:
        outdir = sylph_dir + "/sketches_viral",
        c = SYLPH_VIRAL_C
    threads: get_threads("sylph")
    resources:
        mem_mb = get_mem("sylph_sketch"),
        runtime = 300
    log:
        log_dir + "/sylph/{sample}_viral_sketch.log"
    shell:
        """
        mkdir -p {params.outdir}
        mkdir -p $(dirname {log})
        sylph sketch \
            -1 {input.r1} -2 {input.r2} \
            -c {params.c} \
            -t {threads} \
            -d {params.outdir} \
            -S {wildcards.sample} 2> {log}
        """

## Profile against the viral database (note the -c flag must match the db)
rule sylph_profile_viral:
    input:
        sketch = sylph_dir + "/sketches_viral/{sample}.paired.sylsp",
        db = ancient(sylphDB_dir + "/" + SYLPH_VIRAL_DB_NAME),
    output:
        profile = sylph_dir + "/viral/{sample}_viral_profile.tsv"
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    params:
        c = SYLPH_VIRAL_C
    threads: get_threads("sylph")
    resources:
        mem_mb = get_mem("sylph_profile_viral"),
        runtime = 240
    log:
        log_dir + "/sylph/{sample}_viral_profile.log"
    shell:
        """
        mkdir -p $(dirname {output.profile})
        mkdir -p $(dirname {log})
        sylph profile \
            {input.db} \
            {input.sketch} \
            -t {threads} \
            -o {output.profile} 2> {log}
        """


## Add taxonomic labels to the viral profile
rule sylph_taxprof_viral:
    input:
        profile = sylph_dir + "/viral/{sample}_viral_profile.tsv",
        tax = ancient(sylphDB_dir + "/.sylph_tax_downloaded")
    output:
        taxprof = sylph_dir + "/viral/{sample}_viral_taxprof.tsv"
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    params:
        tax_name = SYLPH_VIRAL_TAX_NAME,
        prefix = sylph_dir + "/viral/{sample}_viral_taxprof",
        tax_dir = sylphDB_dir + "/sylph-tax"
    resources:
        mem_mb = get_mem("sylph_taxprof_viral"),
        runtime = 60
    threads: 4
    log:
        log_dir + "/sylph/{sample}_viral_taxprof.log"
    shell:
        """
        mkdir -p $(dirname {output.taxprof})
        mkdir -p $(dirname {log})
        rm -f {params.prefix}*.sylphmpa
        sylph-tax \
            --taxonomy-dir {params.tax_dir} \
            taxprof \
            {input.profile} \
            -t {params.tax_name} \
            -a \
            -o {params.prefix} > {log} 2>&1

        # sylph-tax writes '<prefix><sample>.sylphmpa'; find it and normalise the name
        produced=$(ls {params.prefix}*.sylphmpa 2>/dev/null | head -1 || true)
        if [ -n "$produced" ]; then
            mv "$produced" {output.taxprof}
        else
            # No viral taxa annotated (e.g. empty/low-content profile) — write empty output
            echo "# No viral taxa annotated for this sample" > {output.taxprof}
            echo "sylph-tax produced no .sylphmpa output; wrote placeholder" >> {log}
        fi
        """


## Merge all viral profiles into one table
rule sylph_merge_viral:
    input:
        taxprofs = expand(sylph_dir + "/viral/{sample}_viral_taxprof.tsv", sample=SAMPLES)
    output:
        merged = sylph_dir + "/table/sylph_viral_merged_abundance.tsv"
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    resources:
        mem_mb = get_mem("sylph_merge_viral"),
        runtime = 80
    threads: 4
    log:
        log_dir + "/sylph/viral_merge.log"
    shell:
        """
        source {GUARDS} {SKIP_dir}

        mkdir -p $(dirname {output.merged})
        mkdir -p $(dirname {log})

        real_files=$(sylphmpa_real {input.taxprofs})
        if [ -n "$real_files" ]; then
            sylph-tax merge $real_files --column relative_abundance -o {output.merged} > {log} 2>&1
        else
            echo "# No viral taxa in any sample - nothing to merge" > {output.merged}
            echo "No usable .sylphmpa files; wrote an empty table" > {log}
        fi
        """


## ──────────────────────────────────────────────────────────────────────────────
## Strain-level Sylph (StrainSpy)
## ──────────────────────────────────────────────────────────────────────────────
## `sylph query` against a GTDB r220 database dereplicated at 99% ANI
## (235,601 genomes) rather than the usual species-representative set, which
## retains within-species diversity and yields per-genome containment ANI
## suitable for strain-level association testing with StrainSpy (an R package).
##
## Database: Mallawaarachchi & Tonkin-Hill, Zenodo 10.5281/zenodo.21796878
## Method:   https://github.com/gtonkinhill/strainspy
##
## The database is built at -c 200, the same subsampling rate sylph_sketch
## already uses, so the existing sketches are reused directly - no separate
## sketching pass is needed (unlike the viral c=100 database).

run_sylph_strain = str(config.get("sylph_strain", False)).lower() not in ("false", "0", "no")

SYLPH_STRAIN_DB_NAME = config.get("sylph_strain_db_name", "gtdb_ordered_99.syldb")
SYLPH_STRAIN_DB_URL  = config.get(
    "sylph_strain_db_url",
    "https://zenodo.org/records/21796878/files/gtdb_ordered_99.syldb?download=1")
SYLPH_STRAIN_DB_MD5  = config.get("sylph_strain_db_md5", "1b7e3a13b93158374959b31d2ca39c1e")

SYLPH_STRAIN_TAX_NAME = config.get("sylph_strain_tax_name", "sylph_DB_taxonomy_99.tsv")
SYLPH_STRAIN_TAX_URL  = config.get(
    "sylph_strain_tax_url",
    "https://zenodo.org/records/21796878/files/sylph_DB_taxonomy_99.tsv?download=1")
SYLPH_STRAIN_TAX_MD5  = config.get("sylph_strain_tax_md5", "878e5e4b607aa666e0399ebf8c42d059")


## Download the 99% ANI database and its taxonomy table (~28.6 GB + 33 MB).
## Both are checksummed: a truncated 28 GB download that looks fine is the
## failure mode that cost us three weeks on the antiSMASH databases.
rule dl_sylph_strain_DB:
    output:
        db  = sylphDB_dir + "/" + SYLPH_STRAIN_DB_NAME,
        tax = sylphDB_dir + "/" + SYLPH_STRAIN_TAX_NAME
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    params:
        db_dir  = sylphDB_dir,
        db_url  = SYLPH_STRAIN_DB_URL,
        db_md5  = SYLPH_STRAIN_DB_MD5,
        tax_url = SYLPH_STRAIN_TAX_URL,
        tax_md5 = SYLPH_STRAIN_TAX_MD5
    resources:
        mem_mb = get_mem("dl_sylph_strain_DB"),
        runtime = 720,
        db_download = 1
    threads: 4
    log:
        log_dir + "/sylph/strain_database_dl.log"
    shell:
        """
        mkdir -p {params.db_dir}
        mkdir -p $(dirname {log})

        fetch_and_check () {{
            target="$1"; url="$2"; want="$3"
            if [ -f "$target" ]; then
                got=$(md5sum "$target" | cut -d' ' -f1)
                if [ "$got" = "$want" ]; then
                    echo "$(basename $target) already present and checksum matches" >> {log}
                    return 0
                fi
                echo "$(basename $target) present but checksum mismatch; re-downloading" >> {log}
                rm -f "$target"
            fi
            wget -O "$target" "$url" 2>> {log}
            got=$(md5sum "$target" | cut -d' ' -f1)
            if [ "$got" != "$want" ]; then
                echo "ERROR: checksum mismatch for $(basename $target): expected $want, got $got" >> {log}
                rm -f "$target"
                exit 1
            fi
            echo "$(basename $target) downloaded, checksum verified" >> {log}
        }}

        fetch_and_check {output.db}  "{params.db_url}"  {params.db_md5}
        fetch_and_check {output.tax} "{params.tax_url}" {params.tax_md5}
        """


## Per-sample strain-level query. Parameters follow the StrainSpy method:
##   sylph query <db> -u --read-seq-id 99.9 -t <threads>
## -u (--estimate-unknown) scales abundance by the estimated unknown fraction;
## --read-seq-id tells sylph the read sequence identity and only applies with -u.
rule sylph_strain_query:
    input:
        sketch = sylph_dir + "/sketches/{sample}.paired.sylsp",
        db     = ancient(sylphDB_dir + "/" + SYLPH_STRAIN_DB_NAME)
    output:
        query = sylph_dir + "/strain/{sample}_strain_query.tsv"
    wildcard_constraints:
        sample = r"[^/]+"
    conda:
        workflow.basedir + "/Workflow/envs/sylph.yaml"
    container:
        get_container("sylph")
    params:
        seq_id = get_param("sylph_strain", "read_seq_id", 99.9)
    threads: get_threads("sylph")
    resources:
        mem_mb = get_mem("sylph_strain_query"),
        runtime = 480
    log:
        log_dir + "/sylph/{sample}_strain_query.log"
    shell:
        """
        mkdir -p $(dirname {output.query})
        mkdir -p $(dirname {log})
        sylph query \
            {input.db} \
            {input.sketch} \
            -u \
            --read-seq-id {params.seq_id} \
            -t {threads} \
            -o {output.query} 2> {log}
        """


## Concatenate the per-sample cANI tables into one long-format table.
## StrainSpy reads the per-sample files directly; this is a convenience for
## anything else downstream, and keeps one artefact per analysis.
rule sylph_strain_merge:
    input:
        queries = expand(sylph_dir + "/strain/{sample}_strain_query.tsv", sample=SAMPLES)
    output:
        merged = sylph_dir + "/table/sylph_strain_cani.tsv"
    resources:
        mem_mb = get_mem("sylph_strain_merge"),
        runtime = 60
    threads: 2
    log:
        log_dir + "/sylph/strain_merge.log"
    shell:
        """
        mkdir -p $(dirname {output.merged})
        mkdir -p $(dirname {log})

        header_written=0
        : > {output.merged}
        for f in {input.queries}; do
            if [ ! -s "$f" ]; then
                echo "WARNING: $f is empty, skipping" >> {log}
                continue
            fi
            if [ "$header_written" -eq 0 ]; then
                head -1 "$f" > {output.merged}
                header_written=1
            fi
            tail -n +2 "$f" >> {output.merged}
        done

        rows=$(( $(wc -l < {output.merged}) - 1 ))
        echo "Merged $(echo {input.queries} | wc -w) sample(s); $rows genome hit(s) total" >> {log}
        """