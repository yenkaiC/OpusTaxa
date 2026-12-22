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
## To move to a newer metapackage, change all three values together: find the
## versioned record on https://zenodo.org/records/5739611 and take its record
## number, filename and md5.
SINGLEM_METAPACKAGE   = config.get(
    "singlem_metapackage", "S7.5.1.GTDB_r232.metapackage_20260805.smpkg.zb")
SINGLEM_ZENODO_RECORD = config.get("singlem_zenodo_record", "24069031")
SINGLEM_ARCHIVE_MD5   = config.get(
    "singlem_archive_md5", "7d0443591d1b02bf6df4f8d58878d171")

## Download SingleM Database
rule dl_singlem_DB:
    output:
        metapackage = directory(singlemDB_dir + "/" + SINGLEM_METAPACKAGE)
    params:
        db_dir  = singlemDB_dir,
        archive = singlemDB_dir + "/" + SINGLEM_METAPACKAGE + ".tar.zst",
        url     = ("https://zenodo.org/records/" + SINGLEM_ZENODO_RECORD
                   + "/files/" + SINGLEM_METAPACKAGE + ".tar.zst?download=1"),
        md5     = SINGLEM_ARCHIVE_MD5,
        retries = 20,           # resume attempts per run
        retry_delay = 120       # seconds between attempts
    conda:
        workflow.basedir + '/Workflow/envs/singlem.yaml'
    container:
        get_container("singlem")
    resources:
        mem_mb = get_mem("dl_singlem_DB"),
        runtime = 480,
        db_download = 1
    threads: 2
    log:
        log_dir + "/singlem/databaseDL.log"
    shell:
        """
        mkdir -p {params.db_dir}
        mkdir -p $(dirname {log})

        # Already extracted and complete?
        if [ -f "{output.metapackage}/CONTENTS.json" ]; then
            echo "SingleM metapackage already extracted" > {log}
            exit 0
        fi

        # Download, or resume, until the archive's checksum matches.
        # An interrupted transfer (timeout, 5xx, dropped connection) keeps the
        # partial file, so the next attempt - or the next run - resumes from it.
        # Only a transfer that finished with the wrong checksum is discarded.
        verified=0
        if [ -f "{params.archive}" ] && [ "$(md5sum "{params.archive}" | cut -d' ' -f1)" = "{params.md5}" ]; then
            verified=1
            echo "Archive present, checksum verified" >> {log}
        fi

        attempt=0
        while [ "$verified" -eq 0 ] && [ "$attempt" -lt {params.retries} ]; do
            attempt=$((attempt + 1))
            echo "Download attempt $attempt of {params.retries}" >> {log}
            code=$(curl -fsSL -C - --connect-timeout 60 --speed-limit 1024 --speed-time 600 \
                        -w '%{{http_code}}' -o "{params.archive}" "{params.url}" 2>> {log}) && rc=0 || rc=$?
            if [ "$rc" -eq 0 ] || [ "$code" = "416" ]; then
                # Transfer finished (416 = nothing left to fetch); the checksum decides.
                if [ "$(md5sum "{params.archive}" | cut -d' ' -f1)" = "{params.md5}" ]; then
                    verified=1
                    echo "Archive downloaded, checksum verified" >> {log}
                else
                    echo "Transfer finished but checksum is wrong; discarding and starting over" >> {log}
                    rm -f "{params.archive}"
                fi
            else
                have=$(stat -c %s "{params.archive}" 2>/dev/null || echo 0)
                echo "Transfer interrupted (curl exit $rc, HTTP $code); keeping partial file ($have bytes), retrying in {params.retry_delay} s" >> {log}
                sleep {params.retry_delay}
            fi
        done

        if [ "$verified" -eq 0 ]; then
            echo "ERROR: no verified archive after {params.retries} attempts. The partial file is kept; re-run to resume." >> {log}
            exit 1
        fi

        tar --use-compress-program=unzstd -xf "{params.archive}" -C {params.db_dir} >> {log} 2>&1

        if [ ! -f "{output.metapackage}/CONTENTS.json" ]; then
            echo "ERROR: {output.metapackage}/CONTENTS.json missing after extraction" >> {log}
            ls -la {params.db_dir} >> {log} 2>&1 || true
            exit 1
        fi

        # Leftover from a previous zenodo_backpack attempt, and the archive we
        # no longer need now that extraction is verified.
        rm -f "{params.db_dir}/md5sums.txt" "{params.archive}"
        echo "Metapackage extracted and verified" >> {log}
        """

## Run SingleM
# Outputs profile and OTU table
rule singlem_profile:
    input:
        r1 = reads_dir + "/{sample}_R1_001.fastq.gz",
        r2 = reads_dir + "/{sample}_R2_001.fastq.gz",
        db = ancient(singlemDB_dir + "/" + SINGLEM_METAPACKAGE)
    output:
        profile = singlem_dir + "/{sample}_profile.tsv",
        otu_table = singlem_dir + "/{sample}_otu-table.tsv"
    conda:
        workflow.basedir + "/Workflow/envs/singlem.yaml"
    container:
        get_container("singlem")
    params:
        db_dir = singlemDB_dir
    threads: get_threads("singlem")
    resources:
        mem_mb = get_mem("singlem_profile"),
        runtime = 1400 
    log:
        log_dir + "/singlem/{sample}_profile.log"
    shell:
        """
        singlem pipe \
            --metapackage "{input.db}" \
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
        db = ancient(singlemDB_dir + "/" + SINGLEM_METAPACKAGE),
        profile = singlem_dir + "/{sample}_profile.tsv"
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
            --metapackage "{input.db}" \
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