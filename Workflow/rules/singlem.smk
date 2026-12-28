## SingleM metapackage - pinned to a specific Zenodo record.
##
## `singlem data` cannot pin a version: its CLI exposes only --output-directory
## and --verify-only, and singlem/metapackage.py:248 calls download_and_extract()
## with the `version=` argument commented out, so it always fetches whatever is
## newest at the series DOI (10.5281/zenodo.5739611). Pinning the versioned
## record number is the only way to keep a dataset reproducible across reruns.
##
## We also extract the archive ourselves: zenodo_backpack 0.2.0 only matches
## "'.tar.gz' in item" (zenodo_backpack/__init__.py:205), so it silently skips a
## .tar.zst and leaves the tarball unextracted.
##
## To move to a newer metapackage, change all four values together: find the
## versioned record on https://zenodo.org/records/5739611 and take its record
## number, filename, archive extension (.tar.gz or .tar.zst) and md5.
##
## The metapackage format must match the SingleM version in the container
## (Workflow/containers/singlem.def). SingleM 0.21.4 reads formats 1-6 only;
## the 7.x metapackages (S7.x) fail with "Bad SingleM metapackage version: 7"
## until a SingleM release supports them. S6.5.0 is the same GTDB r232 data.
SINGLEM_METAPACKAGE   = config.get(
    "singlem_metapackage", "S6.5.0.GTDB_r232.metapackage_20260319.smpkg.zb")
SINGLEM_ZENODO_RECORD = config.get("singlem_zenodo_record", "20150069")
SINGLEM_ARCHIVE_EXT   = config.get("singlem_archive_ext", ".tar.gz")
SINGLEM_ARCHIVE_MD5   = config.get(
    "singlem_archive_md5", "580f9ae9ae6a0972f15665c7397c6369")
if SINGLEM_ARCHIVE_EXT not in (".tar.gz", ".tar.zst"):
    raise ValueError(f"singlem_archive_ext: '{SINGLEM_ARCHIVE_EXT}' must be .tar.gz or .tar.zst")

## The extracted metapackage, and the marker that says it is complete.
## Rules depend on the marker, not the directory: Snakemake deletes a
## directory() output before re-running its job, so a re-run triggered by a
## code or params change would throw away ~40 GB and download it again. A
## re-run now only deletes the empty marker; the rule finds the metapackage
## already extracted and recreates the marker in seconds.
SINGLEM_METAPACKAGE_DIR = singlemDB_dir + "/" + SINGLEM_METAPACKAGE
SINGLEM_DB_MARKER       = singlemDB_dir + "/.download_complete_" + SINGLEM_METAPACKAGE

## Download SingleM Database
# Resumable, parallel download (Workflow/scripts/fetch_archive.sh): an
# interrupted run - dropped connection, Zenodo 5xx, SLURM time limit - keeps
# every byte so far and the next run carries on from there.
rule dl_singlem_DB:
    output:
        marker = SINGLEM_DB_MARKER
    params:
        db_dir      = singlemDB_dir,
        name        = SINGLEM_METAPACKAGE,
        metapackage = SINGLEM_METAPACKAGE_DIR,
        archive     = SINGLEM_METAPACKAGE_DIR + SINGLEM_ARCHIVE_EXT,
        url         = ("https://zenodo.org/records/" + SINGLEM_ZENODO_RECORD
                       + "/files/" + SINGLEM_METAPACKAGE + SINGLEM_ARCHIVE_EXT + "?download=1"),
        unpack      = "gzip -dc" if SINGLEM_ARCHIVE_EXT == ".tar.gz" else "unzstd",
        md5         = SINGLEM_ARCHIVE_MD5,
        fetch       = workflow.basedir + "/Workflow/scripts/fetch_archive.sh",
        connections = get_param("singlem", "download_connections", 4),
        retries     = 20,       # attempts per connection per run
        retry_delay = 120       # seconds between attempts
    conda:
        workflow.basedir + '/Workflow/envs/singlem.yaml'
    container:
        get_container("singlem")
    resources:
        mem_mb = get_mem("dl_singlem_DB"),
        runtime = 720,
        db_download = 1
    threads: 2
    log:
        log_dir + "/singlem/databaseDL.log"
    shell:
        """
        mkdir -p {params.db_dir}
        mkdir -p $(dirname {log})

        # Already extracted, by an earlier run or before this rule used a marker?
        if [ -f "{params.metapackage}/CONTENTS.json" ]; then
            echo "SingleM metapackage already extracted" >> {log}
            touch {output.marker}
            exit 0
        fi

        bash {params.fetch} "{params.url}" "{params.archive}" "{params.md5}" \
            {params.connections} {params.retries} {params.retry_delay} >> {log} 2>&1

        # Extract beside the final location and rename into place only once tar
        # has finished, so a killed extraction never looks like a complete one.
        staging="{params.db_dir}/.extracting"
        rm -rf "$staging"
        mkdir -p "$staging"
        echo "Extracting {params.archive}" >> {log}
        tar --use-compress-program="{params.unpack}" -xf "{params.archive}" -C "$staging" >> {log} 2>&1

        if [ ! -f "$staging/{params.name}/CONTENTS.json" ]; then
            echo "ERROR: archive has no {params.name}/CONTENTS.json; it contains:" >> {log}
            ls -la "$staging" >> {log} 2>&1 || true
            exit 1
        fi
        rm -rf "{params.metapackage}"
        mv "$staging/{params.name}" "{params.metapackage}"
        rmdir "$staging"

        # Leftover from a zenodo_backpack attempt, and the archive we no longer
        # need now that extraction is verified.
        rm -f "{params.db_dir}/md5sums.txt" "{params.archive}"
        touch {output.marker}
        echo "Metapackage extracted and verified" >> {log}
        """

## Run SingleM
# Outputs profile and OTU table
rule singlem_profile:
    input:
        r1 = reads_dir + "/{sample}_R1_001.fastq.gz",
        r2 = reads_dir + "/{sample}_R2_001.fastq.gz",
        db = ancient(SINGLEM_DB_MARKER)
    output:
        profile = singlem_dir + "/{sample}_profile.tsv",
        otu_table = singlem_dir + "/{sample}_otu-table.tsv"
    conda:
        workflow.basedir + "/Workflow/envs/singlem.yaml"
    container:
        get_container("singlem")
    params:
        db_dir = singlemDB_dir,
        metapackage = SINGLEM_METAPACKAGE_DIR
    threads: get_threads("singlem")
    resources:
        mem_mb = get_mem("singlem_profile"),
        runtime = 1400 
    log:
        log_dir + "/singlem/{sample}_profile.log"
    shell:
        """
        singlem pipe \
            --metapackage "{params.metapackage}" \
            -1 {input.r1} -2 {input.r2} \
            --threads {threads} \
            -p {output.profile} \
            --otu-table {output.otu_table} 2> {log}
        """

## Send profile to extract more data
# Utilise the profile made earlier and outputs species abundance, abundance in longform, and a microbial fraction 
rule singlem_extra:
    input:
        r1 = reads_dir + "/{sample}_R1_001.fastq.gz",
        r2 = reads_dir + "/{sample}_R2_001.fastq.gz",
        db = ancient(SINGLEM_DB_MARKER),
        profile = singlem_dir + "/{sample}_profile.tsv"
    params:
        metapackage = SINGLEM_METAPACKAGE_DIR
    output:
        species_by_site = singlem_dir + "/{sample}_species_by_site.tsv",
        longform = singlem_dir + "/{sample}_longform.tsv",
        microbial_fraction = singlem_dir + "/{sample}.spf.tsv"
    conda:
        workflow.basedir + "/Workflow/envs/singlem.yaml"
    container:
        get_container("singlem")
    threads: get_threads("singlem")
    resources:
        mem_mb = get_mem("singlem_extra"),
        runtime = 480
    log:
        log_dir + "/singlem/{sample}_extra.log"
    shell:
        """
        if grep -q "s__" {input.profile}; then
            singlem summarise \
                --input-taxonomic-profile {input.profile} \
                --output-species-by-site-relative-abundance {output.species_by_site} \
                --output-species-by-site-level species >> {log} 2>&1
        else
            sample_name=$(awk 'NR==2 {{print $1}}' {input.profile})
            if [ -z "$sample_name" ]; then sample_name="{wildcards.sample}"; fi
            echo "No species-level assignments in {input.profile}; wrote unassigned-only table" >> {log}
            printf 'taxonomy\\t%s\\nunassigned\\t100.0\\n' "$sample_name" > {output.species_by_site}
        fi

        singlem summarise \
            --input-taxonomic-profile {input.profile} \
            --output-taxonomic-profile-with-extras {output.longform} >> {log} 2>&1

        singlem prokaryotic_fraction \
            --forward {input.r1} --reverse {input.r2} \
            --metapackage "{params.metapackage}" \
            -p {input.profile} > {output.microbial_fraction} 2>> {log}
        """

rule singlem_merged_table:
    input:
        profiles = expand(singlem_dir + "/{sample}_profile.tsv", sample=SAMPLES)
    output:
        merged = singlem_dir + "/table/merged_profile.tsv",
        species_by_site = directory(singlem_dir + "/table/species_by_site/")
    conda:
        workflow.basedir + "/Workflow/envs/singlem.yaml"
    container:
        get_container("singlem")
    log:
        log_dir + "/singlem/merge_table.log"
    resources:
        mem_mb = get_mem("singlem_merged_table"),
        runtime = 120
    threads: 2
    shell:
        """
        mkdir -p {singlem_dir}/table
        mkdir -p {singlem_dir}/table/species_by_site
        
        singlem summarise \
            --input-taxonomic-profiles {input.profiles} \
            --output-taxonomic-profile {output.merged} 2> {log}
        
        singlem summarise \
            --input-taxonomic-profiles {input.profiles} \
            --output-species-by-site-relative-abundance-prefix {output.species_by_site}/merged \
            2>> {log}
        """
        
## Merge prokaryotic fraction tables across all samples
rule singlem_merge_prokaryotic_fraction:
    input:
        spf_files = expand(singlem_dir + "/{sample}.spf.tsv", sample=SAMPLES)
    output:
        merged = singlem_dir + "/table/merged_prokaryotic_fraction.tsv"
    log:
        log_dir + "/singlem/merge_prokaryotic_fraction.log"
    resources:
        mem_mb = get_mem("singlem_merge_prokaryotic_fraction"),
        time = 60
    threads: 2
    shell:
        """
        mkdir -p $(dirname {output.merged})

        head -1 $(echo {input.spf_files} | tr ' ' '\\n' | head -1) > {output.merged}

        for f in {input.spf_files}; do
            tail -n +2 "$f" >> {output.merged}
        done

        total=$(( $(wc -l < {output.merged}) - 1 ))
        nfiles=$(echo {input.spf_files} | wc -w)
        echo "Merged prokaryotic fraction from $nfiles samples ($total rows)" > {log}
        """