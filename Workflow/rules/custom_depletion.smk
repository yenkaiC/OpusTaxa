## Custom read depletion with Deacon (host_removal: custom)
## ===========================================================================
## Removes reads matching anything the user lists, in place of NoHuman:
##   presets  human (panhuman-1), mouse (panmouse-1), phix (bundled phiX174)
##   genomes  FASTA files and/or NCBI assembly accessions (GCF_/GCA_)
##   index    existing Deacon index file(s), added as they are
## Every item becomes a Deacon minimizer index; the indexes are merged into one
## and each sample is filtered against it in a single pass. Downloads, built
## indexes and the merged index are cached under Database/deacon/ and reused
## until the list changes.
##
## Included only when host_removal: custom, so NoHuman runs are unaffected.
## FastQC/MultiQC of the depleted reads run through the shared host-removed
## stage in qc.smk (Reports/FastQC/Step_3_CustomDepletion).
## Guide: docs/custom_depletion.md
## ===========================================================================

import hashlib

DEACON_K, DEACON_W = 31, 15
DEACON_KW = f"k{DEACON_K}w{DEACON_W}"
deaconDB_dir = DB_dir + "/deacon"

# Prebuilt Deacon indexes, fetched with `deacon index fetch`
DEACON_PREBUILT = {
    "human": ("panhuman-1", "Human pangenome: HPRC Year 1 assemblies, T2T-CHM13v2.0 and GRCh38.p14 "
                            "(minimizers shared with FDA-ARGOS bacteria and RefSeq viruses removed)"),
    "mouse": ("panmouse-1", "Mouse: GRCm39 and PRJEB47108 assemblies "
                            "(minimizers shared with FDA-ARGOS bacteria and RefSeq viruses removed)"),
}
# Sequences shipped with OpusTaxa
DEACON_BUNDLED = {
    "phix": ("phix174", workflow.basedir + "/Workflow/resources/phix174.fasta",
             "phiX174 (NC_001422.1), the Illumina sequencing control"),
}
_ACCESSION = re.compile(r"^GC[AF]_\d{9}(\.\d+)?$")


def _as_list(value):
    if value is None or value == "":
        return []
    return [value] if isinstance(value, str) else list(value)


def _slug(text):
    return re.sub(r"[^A-Za-z0-9._-]+", "_", text).strip("_") or "genome"


def _custom_depletion_components():
    """One dict per item in custom_depletion: what it is and where its index will be."""
    cd = config.get("custom_depletion", {}) or {}
    comps = []
    for preset in _as_list(cd.get("presets", ["human"])):
        p = str(preset).strip().lower()
        if p in DEACON_PREBUILT:
            name, desc = DEACON_PREBUILT[p]
            comps.append(dict(item=p, type="preset (prebuilt Deacon index)", source=name, desc=desc,
                              idx=f"{deaconDB_dir}/prebuilt/{name}.{DEACON_KW}.idx"))
        elif p in DEACON_BUNDLED:
            cid, fasta, desc = DEACON_BUNDLED[p]
            comps.append(dict(item=p, type="preset (bundled sequence)", source=cid, desc=desc,
                              fasta=fasta, cid=cid,
                              idx=f"{deaconDB_dir}/components/{cid}.{DEACON_KW}.idx"))
        else:
            raise ValueError(f"custom_depletion: unknown preset '{preset}'. Available presets: "
                             + ", ".join(list(DEACON_PREBUILT) + list(DEACON_BUNDLED)))
    for genome in _as_list(cd.get("genomes", [])):
        g = str(genome).strip()
        if _ACCESSION.match(g):
            comps.append(dict(item=g, type="NCBI accession", source=g, desc="",
                              fasta=f"{deaconDB_dir}/genomes/{g}.fna.gz", cid=g,
                              info=f"{deaconDB_dir}/genomes/{g}.info.tsv",
                              idx=f"{deaconDB_dir}/components/{g}.{DEACON_KW}.idx"))
        elif os.path.isfile(g):
            path = os.path.abspath(g)
            stem = re.sub(r"\.(fa|fasta|fna|fas)(\.gz)?$", "", os.path.basename(path), flags=re.I)
            cid = f"{_slug(stem)}_{hashlib.sha1(path.encode()).hexdigest()[:8]}"
            comps.append(dict(item=os.path.basename(path), type="FASTA file", source=path, desc="",
                              fasta=path, cid=cid,
                              idx=f"{deaconDB_dir}/components/{cid}.{DEACON_KW}.idx"))
        else:
            raise ValueError(f"custom_depletion: genome '{g}' is neither an existing FASTA file nor an "
                             "NCBI assembly accession (GCF_/GCA_ followed by 9 digits, e.g. GCF_000001635.27)")
    for index in _as_list(cd.get("index", [])):
        path = os.path.abspath(str(index).strip())
        if not os.path.isfile(path):
            raise ValueError(f"custom_depletion: index file '{index}' not found")
        comps.append(dict(item=os.path.basename(path), type="Deacon index (user)", source=path,
                          desc="", idx=path))
    # drop exact duplicates, keep order
    seen, unique = set(), []
    for c in comps:
        if c["idx"] not in seen:
            seen.add(c["idx"])
            unique.append(c)
    if not unique:
        raise ValueError("host_removal: custom needs at least one entry under custom_depletion "
                         "(presets, genomes or index). See docs/custom_depletion.md")
    return unique


CUSTOM_DEPLETION_COMPONENTS = _custom_depletion_components()
_cd_key = "\n".join(sorted(f"{c['type']}|{c['source']}" for c in CUSTOM_DEPLETION_COMPONENTS))
CUSTOM_DEPLETION_ID = hashlib.sha1(f"{DEACON_KW}\n{_cd_key}".encode()).hexdigest()[:12]
CUSTOM_DEPLETION_INDEX = f"{deaconDB_dir}/combined/{CUSTOM_DEPLETION_ID}.{DEACON_KW}.idx"
CUSTOM_DEPLETION_COUNTS = f"{deaconDB_dir}/combined/{CUSTOM_DEPLETION_ID}.counts.tsv"
CUSTOM_DEPLETION_MANIFEST = f"{deaconDB_dir}/combined/{CUSTOM_DEPLETION_ID}.manifest.tsv"
CUSTOM_DEPLETION_SUMMARY = custom_depletion_dir + "/custom_depletion_summary.tsv"
CUSTOM_DEPLETION_KEEP_REMOVED = str((config.get("custom_depletion", {}) or {}).get(
    "keep_removed", False)).lower() not in ("false", "0", "no")
DEACON_ABS = get_param("deacon", "abs_threshold", 2)
DEACON_REL = get_param("deacon", "rel_threshold", 0.01)

_cd_fasta = {c["cid"]: c["fasta"] for c in CUSTOM_DEPLETION_COMPONENTS if "cid" in c}
_cd_accessions = [c["source"] for c in CUSTOM_DEPLETION_COMPONENTS if c["type"] == "NCBI accession"]
_cd_prebuilt = [c["source"] for c in CUSTOM_DEPLETION_COMPONENTS if c["type"].startswith("preset (prebuilt")]


def _alternation(values):
    return "|".join(re.escape(v) for v in values) if values else "IMPOSSIBLE_MATCH_PLACEHOLDER"


print("Custom depletion (Deacon) will remove reads matching: "
      + ", ".join(c["item"] for c in CUSTOM_DEPLETION_COMPONENTS))
if not any(c["item"] == "human" for c in CUSTOM_DEPLETION_COMPONENTS) and not environmental:
    print("NOTE: 'human' is not in custom_depletion presets, so human reads will NOT be removed. "
          "Add it if your samples may contain human DNA (e.g. from handling).")


## Prebuilt indexes (human, mouse). Needs internet: run once on a login node if
## compute nodes are offline:  snakemake --until deacon_index_combine
rule dl_deacon_index:
    output:
        deaconDB_dir + "/prebuilt/{name}." + DEACON_KW + ".idx"
    wildcard_constraints:
        name = _alternation(_cd_prebuilt)
    conda:
        "../envs/deacon.yaml"
    container:
        get_container("deacon")
    priority: 100
    threads: 1
    resources:
        mem_mb = get_mem("dl_deacon_index"),
        runtime = 240
    log:
        log_dir + "/custom_depletion/dl_{name}.log"
    shell:
        "deacon index fetch {wildcards.name} -k " + str(DEACON_K) + " -w " + str(DEACON_W)
        + " -o {output} > {log} 2>&1"


## Genomes given as NCBI assembly accessions
rule dl_depletion_genome:
    output:
        fna  = deaconDB_dir + "/genomes/{acc}.fna.gz",
        info = deaconDB_dir + "/genomes/{acc}.info.tsv"
    wildcard_constraints:
        acc = _alternation(_cd_accessions)
    conda:
        "../envs/deacon.yaml"
    container:
        get_container("deacon")
    params:
        dir = deaconDB_dir + "/genomes"
    priority: 100
    threads: 1
    resources:
        mem_mb = get_mem("dl_depletion_genome"),
        runtime = 480
    log:
        log_dir + "/custom_depletion/dl_{acc}.log"
    shell:
        """
        mkdir -p {params.dir}
        tmp=$(mktemp -d {params.dir}/.{wildcards.acc}.XXXXXX)
        datasets download genome accession {wildcards.acc} --include genome \
            --filename "$tmp/package.zip" --no-progressbar > {log} 2>&1
        unzip -q -o "$tmp/package.zip" -d "$tmp" >> {log} 2>&1
        fna=$(find "$tmp/ncbi_dataset/data" -name "*_genomic.fna" | sort)
        if [ -z "$fna" ]; then
            echo "ERROR: NCBI returned no genome sequence for {wildcards.acc}. Check the accession." >> {log}
            rm -rf "$tmp"; exit 1
        fi
        cat $fna | gzip -c > {output.fna}.tmp && mv {output.fna}.tmp {output.fna}
        report="$tmp/ncbi_dataset/data/assembly_data_report.jsonl"
        organism=$(grep -o '"organismName": *"[^"]*"' "$report" 2>/dev/null | head -1 | sed 's/.*: *"//; s/"$//')
        assembly=$(grep -o '"assemblyName": *"[^"]*"' "$report" 2>/dev/null | head -1 | sed 's/.*: *"//; s/"$//')
        printf 'accession\\torganism\\tassembly\\n%s\\t%s\\t%s\\n' "{wildcards.acc}" "$organism" "$assembly" > {output.info}
        rm -rf "$tmp"
        """


## One index per FASTA (bundled phiX, user files, downloaded accessions)
rule deacon_index_build:
    input:
        lambda wc: _cd_fasta[wc.cid]
    output:
        deaconDB_dir + "/components/{cid}." + DEACON_KW + ".idx"
    wildcard_constraints:
        cid = _alternation(list(_cd_fasta))
    conda:
        "../envs/deacon.yaml"
    container:
        get_container("deacon")
    threads: get_threads("deacon")
    resources:
        mem_mb = get_mem("deacon_index_build"),
        runtime = 120
    log:
        log_dir + "/custom_depletion/index_{cid}.log"
    shell:
        "deacon index build -k " + str(DEACON_K) + " -w " + str(DEACON_W)
        + " -t {threads} -o {output} {input} > {log} 2>&1"


## Merge everything into one index, and record each part's size
rule deacon_index_combine:
    input:
        [c["idx"] for c in CUSTOM_DEPLETION_COMPONENTS]
    output:
        idx    = CUSTOM_DEPLETION_INDEX,
        counts = CUSTOM_DEPLETION_COUNTS
    conda:
        "../envs/deacon.yaml"
    container:
        get_container("deacon")
    threads: 1
    resources:
        mem_mb = get_mem("deacon_index_combine"),
        runtime = 60
    log:
        log_dir + "/custom_depletion/index_combine.log"
    shell:
        """
        deacon index union -o {output.idx} {input} > {log} 2>&1
        : > {output.counts}
        for f in {input} {output.idx}; do
            n=$(deacon index info "$f" 2>&1 | awk -F': *' '/Distinct minimizer count/ {{print $2}}')
            printf '%s\\t%s\\n' "$f" "$n" >> {output.counts}
        done
        """


## Human-readable list of what the index removes (used by the QC report and
## the versions file)
localrules: custom_depletion_manifest, custom_depletion_summary

rule custom_depletion_manifest:
    input:
        counts = CUSTOM_DEPLETION_COUNTS,
        info   = [c["info"] for c in CUSTOM_DEPLETION_COMPONENTS if "info" in c]
    output:
        CUSTOM_DEPLETION_MANIFEST
    run:
        counts = {}
        with open(input.counts) as fh:
            for line in fh:
                path, _, n = line.rstrip("\n").partition("\t")
                counts[path] = n
        with open(output[0], "w") as out:
            out.write("item\ttype\tsource\tdescription\tminimizers\n")
            for c in CUSTOM_DEPLETION_COMPONENTS:
                desc = c["desc"]
                if "info" in c and os.path.exists(c["info"]):
                    with open(c["info"]) as fh:
                        rows = fh.read().splitlines()
                    if len(rows) > 1:
                        _, organism, assembly = (rows[1].split("\t") + ["", "", ""])[:3]
                        desc = " ".join(x for x in (organism, f"({assembly})" if assembly else "") if x)
                out.write("\t".join([c["item"], c["type"], c["source"], desc,
                                     counts.get(c["idx"], "")]) + "\n")
            out.write("\t".join(["combined index", "Deacon index (all of the above)",
                                 CUSTOM_DEPLETION_INDEX, f"k={DEACON_K}, w={DEACON_W}",
                                 counts.get(CUSTOM_DEPLETION_INDEX, "")]) + "\n")


## Remove matching reads from each sample (replaces NoHuman's step)
rule custom_depletion:
    input:
        r1    = trimmed_dir + "/{sample}_R1_001.fastq.gz",   # fastp output, or kept trimmed reads
        r2    = trimmed_dir + "/{sample}_R2_001.fastq.gz",
        index = CUSTOM_DEPLETION_INDEX
    output:
        r1      = custom_depletion_dir + "/{sample}_R1_001.fastq.gz",
        r2      = custom_depletion_dir + "/{sample}_R2_001.fastq.gz",
        summary = custom_depletion_dir + "/summary/{sample}.json",
        **({"removed_r1": custom_depletion_dir + "/removed/{sample}_R1_001.fastq.gz",
            "removed_r2": custom_depletion_dir + "/removed/{sample}_R2_001.fastq.gz"}
           if CUSTOM_DEPLETION_KEEP_REMOVED else {})
    conda:
        "../envs/deacon.yaml"
    container:
        get_container("deacon")
    params:
        abs_threshold = DEACON_ABS,
        rel_threshold = DEACON_REL,
        keep_removed  = CUSTOM_DEPLETION_KEEP_REMOVED,
        removed_r1    = custom_depletion_dir + "/removed/{sample}_R1_001.fastq.gz",
        removed_r2    = custom_depletion_dir + "/removed/{sample}_R2_001.fastq.gz"
    priority: 50
    threads: get_threads("deacon")
    resources:
        mem_mb = get_mem("custom_depletion"),
        runtime = 480
    log:
        log_dir + "/custom_depletion/{sample}.log"
    shell:
        """
        mkdir -p $(dirname {output.summary})
        deacon filter -d -a {params.abs_threshold} -r {params.rel_threshold} -t {threads} \
            -s {output.summary} -o {output.r1} -O {output.r2} \
            {input.index} {input.r1} {input.r2} > {log} 2>&1
        if [ "{params.keep_removed}" = "True" ]; then
            mkdir -p $(dirname {params.removed_r1})
            deacon filter -a {params.abs_threshold} -r {params.rel_threshold} -t {threads} \
                -o {params.removed_r1} -O {params.removed_r2} \
                {input.index} {input.r1} {input.r2} >> {log} 2>&1
        fi
        """


## One table for all samples, in the same layout as nohuman_summary.tsv
rule custom_depletion_summary:
    input:
        expand(custom_depletion_dir + "/summary/{sample}.json", sample=SAMPLES)
    output:
        CUSTOM_DEPLETION_SUMMARY
    run:
        import json
        with open(output[0], "w") as out:
            out.write("sample\ttotal_reads\tremoved_reads\tremoved_percent\tkept_reads\tkept_percent\n")
            for sample, path in zip(SAMPLES, input):
                with open(path) as fh:
                    d = json.load(fh)
                total, removed = int(d.get("seqs_in", 0)), int(d.get("seqs_removed", 0))
                kept = total - removed
                pct = (lambda n: f"{100 * n / total:.2f}" if total else "NA")
                out.write(f"{sample}\t{total}\t{removed}\t{pct(removed)}\t{kept}\t{pct(kept)}\n")