configfile: os.path.join("config","config.yaml")

## Load rules

include: workflow.basedir + "/Workflow/rules/initialise.smk"
# Preprocessing rules are loaded only for the steps this run performs
# (start_from in config.yaml; see docs/starting_points.md).
if START_FROM == "raw":
    include: workflow.basedir + "/Workflow/rules/sra.smk"
    include: workflow.basedir + "/Workflow/rules/fastp.smk"
if START_FROM in ("raw", "trimmed"):
    include: workflow.basedir + "/Workflow/rules/nohuman.smk"
# Custom depletion with Deacon, in place of NoHuman (host_removal: custom)
if run_custom_depletion:
    include: workflow.basedir + "/Workflow/rules/custom_depletion.smk"
include: workflow.basedir + "/Workflow/rules/nonpareil.smk"
include: workflow.basedir + "/Workflow/rules/metaphlan.smk"
include: workflow.basedir + "/Workflow/rules/singlem.smk"
include: workflow.basedir + "/Workflow/rules/kraken2.smk"
include: workflow.basedir + "/Workflow/rules/qc.smk"
if START_FROM == "assembly":
    include: workflow.basedir + "/Workflow/rules/import_assemblies.smk"
else:
    include: workflow.basedir + "/Workflow/rules/metaspades.smk"
include: workflow.basedir + "/Workflow/rules/mlp.smk"
include: workflow.basedir + "/Workflow/rules/humann.smk"
include: workflow.basedir + "/Workflow/rules/rgi.smk"
include: workflow.basedir + "/Workflow/rules/antismash.smk"
include: workflow.basedir + "/Workflow/rules/strainphlan.smk"
include: workflow.basedir + "/Workflow/rules/prodigal_gv.smk"
include: workflow.basedir + "/Workflow/rules/genomad.smk"
include: workflow.basedir + "/Workflow/rules/sylph.smk"
include: workflow.basedir + "/Workflow/rules/provenance.smk"
include: workflow.basedir + "/Workflow/rules/qc_report.smk"

## Define Outputs
rule all:
    input:
        # Provenance: tool and database versions used by this run
        versions_file,

        # Per-sample QC report (PDF + TSVs)
        qc_report_dir + "/OpusTaxa_QC_report.pdf" if run_qc_report else [],
        
        # Data processing and QC
        # (FastQC and MultiQC only for the read stages this run has: READ_STAGES)
        expand(reads_dir + "/{sample}_R1_001.fastq.gz", sample=SAMPLES) if READ_STAGES else [],
        expand(reads_dir + "/{sample}_R2_001.fastq.gz", sample=SAMPLES) if READ_STAGES else [],
        expand(raw_qc_dir + "/{sample}_R1_001_fastqc.html", sample=SAMPLES) if "raw" in READ_STAGES else [],
        expand(raw_qc_dir + "/{sample}_R2_001_fastqc.html", sample=SAMPLES) if "raw" in READ_STAGES else [],
        expand(fastp_qc_dir + "/{sample}_R1_001_fastqc.html", sample=SAMPLES) if "trimmed" in READ_STAGES else [],
        expand(fastp_qc_dir + "/{sample}_R2_001_fastqc.html", sample=SAMPLES) if "trimmed" in READ_STAGES else [],
        
        # NoHuman Human Read Extraction
        nohuman_dir + "/nohuman_summary.tsv" if run_nohuman else [],

        # Custom depletion with Deacon (host_removal: custom)
        CUSTOM_DEPLETION_SUMMARY if run_custom_depletion else [],
        CUSTOM_DEPLETION_MANIFEST if run_custom_depletion else [],

        # MultiQC reports
        multiqc_reports,

        # Nonpareil coverage estimation
        expand(nonpareil_dir + "/{sample}.npo", sample=SAMPLES) if run_nonpareil else [],
        nonpareil_report_dir + "/table/nonpareil_summary.tsv" if run_nonpareil else [],
        nonpareil_report_dir + "/table/nonpareil_curves.pdf" if run_nonpareil else [],
        
        ## Runs below can be conditional
        # SingleM
        expand(singlem_dir + "/{sample}_otu-table.tsv", sample=SAMPLES) if run_singlem else [],
        expand(singlem_dir + "/{sample}.spf.tsv", sample=SAMPLES) if run_singlem else [],
        # Merged table for SingleM
        singlem_dir + "/table/merged_profile.tsv" if run_singlem else [],
        directory(singlem_dir + "/table/species_by_site/") if run_singlem else [],
        singlem_dir + "/table/merged_prokaryotic_fraction.tsv" if run_singlem else [],
        
        # MetaPhlAn
        expand(metaphlan_dir + "/{sample}_profile.txt", sample=SAMPLES) if run_metaphlan else [],
        expand(metaphlan_dir + "/{sample}_bowtie.bz2", sample=SAMPLES) if run_metaphlan else [],
        # Merged table for MetaPhlAn
        metaphlan_dir + "/table/abundance_all.txt" if run_metaphlan else [],
        metaphlan_dir + "/table/abundance_species.txt" if run_metaphlan else [],
        # Read counts (estimated reads per clade) + per-sample library sizes
        metaphlan_dir + "/table/counts_all.txt" if run_metaphlan else [],
        metaphlan_dir + "/table/counts_species.txt" if run_metaphlan else [],
        metaphlan_dir + "/table/library_sizes.txt" if run_metaphlan else [],

        expand(strainphlan_dir + "/output/{species}/RAxML_bestTree.{species}.StrainPhlAn4.tre",
        species=STRAINPHLAN_SPECIES) if run_strainphlan and STRAINPHLAN_SPECIES else [],
        strainphlan_dir + "/print_clades_only.tsv" if run_strainphlan else [],

        # Kraken2
        expand(kraken2_dir + "/{sample}_report.txt", sample=SAMPLES) if run_kraken2 else [],
        expand(kraken2_dir + "/{sample}_bracken.txt", sample=SAMPLES) if run_kraken2 else [],
        # Combined Bracken table
        kraken2_dir + "/table/combined_bracken_species.txt" if run_kraken2 else [],
        
        # metaSPAdes assembly
        expand(metaspades_dir + "/{sample}/contigs.fasta", sample=SAMPLES) if run_metaspades else [],
        expand(metaspades_dir + "/{sample}/scaffolds.fasta", sample=SAMPLES) if run_metaspades else [],

        # Microbial Load Predictor (requries metaphlan)
        mlp_dir + "/.mlp_package_installed" if run_mlp else [],
        mlp_dir + "/load.tsv" if run_mlp else [],
        mlp_dir + "/qmp.tsv"  if run_mlp else [],

        # HUMAnN - requires MetaPhlAn (conditional)
        humann_dir + "/merged/genefamilies_cpm_unstratified.tsv" if run_humann else [],
        humann_dir + "/merged/pathabundance_cpm_unstratified.tsv" if run_humann else [],
        humann_dir + "/merged/pathcoverage_joined_unstratified.tsv" if run_humann else [],

        # RGI - Resistome analysis
        DB_dir + "/card/.download_complete" if run_rgi else [],
        expand(rgi_dir + "/{sample}/contigs/{sample}_rgi.txt", sample=SAMPLES) if run_rgi else [],
        expand(rgi_dir + "/{sample}/contigs/{sample}_rgi.json", sample=SAMPLES) if run_rgi else [],
        rgi_dir + "/table/rgi_merged.tsv" if run_rgi else [],

        # AntiSMASH - Biosynthetic gene clusters (requires metaspades)
        expand(antismash_dir + "/{sample}/.antismash_complete", sample=SAMPLES) if run_antismash else [],
        antismash_dir + "/table/antismash_summary.tsv" if run_antismash else [],  

        # Prodigal-GV
        expand(prodigalgv_dir + "/{sample}/{sample}_proteins.faa", sample=SAMPLES) if run_prodigalgv else [],
        prodigalgv_dir + "/table/prodigal_gv_summary.tsv" if run_prodigalgv else [],
        prodigalgv_dir + "/table/prodigal_gv_genes.tsv.gz" if run_prodigalgv else [],

        # geNomad - Plasmid and virus identification (requires metaspades)
        expand(genomad_dir + "/{sample}/.genomad_complete", sample=SAMPLES) if run_genomad else [],
        genomad_dir + "/table/genomad_plasmid_summary.tsv" if run_genomad else [],
        genomad_dir + "/table/genomad_virus_summary.tsv"   if run_genomad else [], 
        
        # Sylph taxonomic profiling
        expand(sylph_dir + "/{sample}_taxprof.tsv", sample=SAMPLES) if run_sylph else [],
        sylph_dir + "/table/sylph_merged_abundance.tsv" if run_sylph else [],
        sylph_dir + "/table/sylph_merged_ani.tsv" if run_sylph else [],
        # Sylph viral profiling
        expand(sylph_dir + "/viral/{sample}_viral_taxprof.tsv", sample=SAMPLES) if run_sylph_viral else [],
        sylph_dir + "/table/sylph_viral_merged_abundance.tsv" if run_sylph_viral else [],
        # Sylph strain-level profiling (StrainSpy)
        expand(sylph_dir + "/strain/{sample}_strain_query.tsv", sample=SAMPLES) if run_sylph_strain else [],
        sylph_dir + "/table/sylph_strain_cani.tsv" if run_sylph_strain else [],
        
## Collate the per-sample skip markers written by Workflow/scripts/guards.sh
## into one table, so it is obvious afterwards which zero columns mean
## "no data" rather than "nothing detected".
onsuccess:
    collate_skips()
onerror:
    collate_skips()

## Check what one should be running
print("Config values:")
print(f"  Start from: {START_FROM}")
print(f"  Test files: {run_test}")
print(f"  SRA download: {download_sra}")
print(f"  Nonpareil: {run_nonpareil}")
print(f"  MetaPhlAn: {run_metaphlan}")
print(f"  SingleM: {run_singlem}")
print(f"  Kraken2: {run_kraken2}")
print(f"  HUMAnN: {run_humann}")
print(f"  metaSPAdes: {run_metaspades}")
print(f"  MLP: {run_mlp}")
print(f"  RGI: {run_rgi}")
print(f"  AntiSMASH: {run_antismash}")
print(f"  Prodigal-GV: {run_prodigalgv}")
print(f"  geNomad: {run_genomad}")
print(f"  Sylph: {run_sylph}")
print(f"  Sylph viral: {run_sylph_viral}")
print(f"  Sylph strain: {run_sylph_strain}")