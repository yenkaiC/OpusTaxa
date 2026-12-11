## Import assemblies kept from an earlier run (start_from: assembly).
## Used in place of metaspades.smk. Each assembly found by detect_assemblies()
## in initialise.smk is placed at the paths the contig-based modules read:
##   {metaspades_dir}/{sample}/contigs.fasta     RGI, antiSMASH, geNomad, QC report
##   {metaspades_dir}/{sample}/scaffolds.fasta   Prodigal-GV
## Plain FASTA files are symlinked; gzipped ones are decompressed. A sample
## with only one FASTA uses it for both. Original files are never modified, and
## files already in place (metaSPAdes folders in Data/MetaSPAdes) are used as is.

def _import_plan(kind):
    """{sample: source path} for the samples whose `kind` file is not already in place."""
    plan = {}
    for s, a in ASSEMBLIES.items():
        target = os.path.join(metaspades_dir, s, kind + ".fasta")
        source = a["scaffolds"] if kind == "scaffolds" and a["scaffolds"] else a["contigs"]
        if kind == "scaffolds" and not a["scaffolds"]:
            # No scaffolds: reuse the imported contigs (decompressed if need be)
            source = os.path.join(metaspades_dir, s, "contigs.fasta")
        if os.path.abspath(source) != os.path.abspath(target):
            plan[s] = source
    return plan

_IMPORT_CONTIGS = _import_plan("contigs")
_IMPORT_SCAFFOLDS = _import_plan("scaffolds")

def _sample_constraint(samples):
    return "|".join(re.escape(s) for s in samples) if samples else "IMPOSSIBLE_MATCH_PLACEHOLDER"

_IMPORT_SHELL = """
    mkdir -p $(dirname {output}) $(dirname {log})
    src=$(readlink -f {input})
    case "$src" in
        *.gz) gzip -dc "$src" > {output} ;;
        *)    ln -sf "$src" {output} ;;
    esac
    echo "Imported $src -> {output}" > {log}
"""

rule import_contigs:
    input:
        lambda wc: _IMPORT_CONTIGS[wc.sample]
    output:
        metaspades_dir + "/{sample}/contigs.fasta"
    wildcard_constraints:
        sample = _sample_constraint(_IMPORT_CONTIGS)
    log:
        log_dir + "/import_assemblies/{sample}_contigs.log"
    resources:
        mem_mb = get_mem("import_assemblies", 4000),
        runtime = 60
    threads: 1
    shell:
        _IMPORT_SHELL

rule import_scaffolds:
    input:
        lambda wc: _IMPORT_SCAFFOLDS[wc.sample]
    output:
        metaspades_dir + "/{sample}/scaffolds.fasta"
    wildcard_constraints:
        sample = _sample_constraint(_IMPORT_SCAFFOLDS)
    log:
        log_dir + "/import_assemblies/{sample}_scaffolds.log"
    resources:
        mem_mb = get_mem("import_assemblies", 4000),
        runtime = 60
    threads: 1
    shell:
        _IMPORT_SHELL
