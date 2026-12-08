## geNomad - Identification of plasmids and viruses from assembled contigs
## Classifies contigs as chromosomal, plasmid, or viral using a hybrid marker-based + neural network approach

## Download geNomad database
rule dl_genomad_db:
    output:
        checkpoint = DB_dir + "/genomad/.download_complete"
    conda:
        "../envs/genomad.yaml"
    container:
        get_container("genomad")
    params:
        db_root  = DB_dir + "/genomad",       # download-database creates genomad_db/ inside this
    resources:
        mem_mb = get_mem("dl_genomad_db"), #16GB
        runtime = 480,
        db_download = 1
    threads: 2
    log:
        log_dir + "/genomad/database_dl.log"
    shell:
        """
        mkdir -p {params.db_root}
        if [ ! -f "{params.db_root}/genomad_db/version.txt" ]; then
            genomad download-database {params.db_root} > {log} 2>&1
        else
            echo "geNomad database already exists, skipping download" > {log}
        fi
        touch {output.checkpoint}
        """

## Run geNomad end-to-end on assembled contigs
rule genomad:
    input:
        contigs  = metaspades_dir + "/{sample}/contigs.fasta",
        db       = ancient(DB_dir + "/genomad/.download_complete")
    output:
        plasmid_summary  = genomad_dir + "/{sample}/contigs_summary/{sample}_plasmid_summary.tsv",
        virus_summary    = genomad_dir + "/{sample}/contigs_summary/{sample}_virus_summary.tsv",
        plasmid_fna      = genomad_dir + "/{sample}/contigs_summary/{sample}_plasmid.fna",
        virus_fna        = genomad_dir + "/{sample}/contigs_summary/{sample}_virus.fna",
        plasmid_genes    = genomad_dir + "/{sample}/contigs_summary/{sample}_plasmid_genes.tsv",
        virus_genes      = genomad_dir + "/{sample}/contigs_summary/{sample}_virus_genes.tsv",
        complete         = touch(genomad_dir + "/{sample}/.genomad_complete")
    conda:
        "../envs/genomad.yaml"
    container:
        get_container("genomad")
    params:
        db_dir   = DB_dir + "/genomad/genomad_db",
        out_dir  = genomad_dir + "/{sample}",
        splits   = get_param("genomad", "splits", 8),
        min_score     = get_param("genomad", "min_score", 0.7),
        min_num_genes = get_param("genomad", "min_number_genes", 1)
    threads: get_threads("genomad")
    resources:
        mem_mb = get_mem("genomad"),
        runtime = 720
    log:
        log_dir + "/genomad/{sample}.log"
    shell:
        """
        source {GUARDS} {SKIP_dir}
        
        mkdir -p {params.out_dir}/contigs_summary

        # geNomad aborts on a FASTA with no records
        if ! fasta_has_records {input.contigs}; then
            skip_note genomad {wildcards.sample} "no contigs assembled" {log}
            printf 'seq_name\tlength\ttopology\tn_genes\tgenetic_code\tvirus_score\tfdr\tn_hallmarks\tmarker_enrichment\ttaxonomy\n' \
                > {output.virus_summary}
            printf 'seq_name\tlength\ttopology\tn_genes\tgenetic_code\tplasmid_score\tfdr\tn_hallmarks\tmarker_enrichment\tconjugation_genes\tamr_genes\n' \
                > {output.plasmid_summary}
            printf 'gene\tstart\tend\tlength\tstrand\tgc_content\tgenetic_code\trbs_motif\tmarker\tevalue\tbitscore\tuscg\tplasmid_hallmark\tvirus_hallmark\ttaxid\ttaxname\tannotation_conjscan\tannotation_amr\tannotation_accessions\tannotation_description\n' \
                | tee {output.plasmid_genes} > {output.virus_genes}
            : > {output.plasmid_fna}
            : > {output.virus_fna}
            exit 0
        fi
        
        genomad end-to-end \
            --cleanup \
            --splits {params.splits} \
            --min-score {params.min_score} \
            --min-number-genes {params.min_num_genes} \
            --threads {threads} \
            {input.contigs} \
            {params.out_dir} \
            {params.db_dir} > {log} 2>&1

        # Rename outputs from contigs_* to <sample>_* for clarity.
        # No `cd`: {log} is a relative path and would stop resolving inside the loop.
        for f in {params.out_dir}/contigs_summary/contigs_*; do
            [ -e "$f" ] || continue
            base=$(basename "$f")
            mv "$f" "{params.out_dir}/contigs_summary/{wildcards.sample}_${{base#contigs_}}" >> {log} 2>&1
        done
        """

## Merge geNomad plasmid and virus summaries across all samples
rule genomad_summary_table:
    input:
        complete = expand(genomad_dir + "/{sample}/.genomad_complete", sample=SAMPLES)
    output:
        plasmid_merged = genomad_dir + "/table/genomad_plasmid_summary.tsv",
        virus_merged   = genomad_dir + "/table/genomad_virus_summary.tsv"
    params:
        genomad_dir = genomad_dir,
        samples     = " ".join(SAMPLES)
    log:
        log_dir + "/genomad/summary_table.log"
    resources:
        mem_mb = get_mem("genomad_summary_table"),
        runtime = 45
    threads: 2
    shell:
        """
        mkdir -p {params.genomad_dir}/table

        for element_type in plasmid virus; do

            if [ "$element_type" = "plasmid" ]; then
                outfile="{output.plasmid_merged}"
            else
                outfile="{output.virus_merged}"
            fi

            header_written=0
            > "$outfile"

            for sample in {params.samples}; do
                tsv="{params.genomad_dir}/${{sample}}/contigs_summary/${{sample}}_${{element_type}}_summary.tsv"

                if [ ! -f "$tsv" ]; then
                    echo "WARNING: $tsv not found, skipping" >> {log}
                    continue
                fi

                if [ "$header_written" -eq 0 ]; then
                    # Print header with sample column prepended
                    head -1 "$tsv" | awk '{{print "sample\t" $0}}' >> "$outfile"
                    header_written=1
                fi

                # Print data rows with sample name prepended, skipping header
                tail -n +2 "$tsv" | awk -v s="$sample" '{{print s"\t"$0}}' >> "$outfile"
            done

        done

        echo "Merged geNomad summaries for $(echo {params.samples} | wc -w) samples" > {log}
        """