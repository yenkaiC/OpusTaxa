#!/usr/bin/env python3
"""
OpusTaxa per-sample QC report
=============================

Collects QC metrics from the outputs of whichever OpusTaxa modules were run,
applies PASS / WARN / FAIL thresholds, and writes:

    qc_summary.tsv              one row per sample: type, status, reasons
    qc_per_sample_metrics.tsv   every metric collected, one row per sample
    qc_batch_statistics.tsv     min / Q1 / median / mean / Q3 / max per metric
    qc_profiler_concordance.tsv pairwise Bray-Curtis per sample (2+ profilers)
    OpusTaxa_QC_report.pdf      all of the above, plus figures

Modules that were not run are simply absent: no empty sections, no NA columns.

Runs from Snakemake (``script:`` directive) or standalone:

    python qc_report.py --sources sources.json --settings settings.json \
                        --outdir Reports/QC_Report
"""

import argparse
import datetime
import json
import math
import os
import re
import sys
import textwrap
import zipfile

import numpy as np
import pandas as pd
import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.backends.backend_pdf import PdfPages  # noqa: E402
from matplotlib.patches import Rectangle  # noqa: E402

# ─────────────────────────────────────────────────────────────────────────────
# Default settings (anything in config `qc_report_settings` overrides these)
# ─────────────────────────────────────────────────────────────────────────────
DEFAULTS = {
    # Which profiler supplies the genus profile used for the kitome and
    # negative-control similarity checks. auto = first that was run of
    # metaphlan, sylph, kraken2, singlem.
    "primary_profiler": "auto",
    # Taxa below this relative abundance (%) are not counted for richness.
    "min_abundance_pct": 0.01,
    # Optional TSV (sample <tab> type) with type = sample / negative / positive.
    "sample_types": "",
    # Sample names matching these are labelled as controls when not listed
    # in the sample_types file. Set to "" to switch off.
    "negative_control_regex": r"(?i)(^|[_\-.])(blank|neg|negative|ntc|nc|ext(raction)?[_\-]?(ctrl|control|blank)|kit[_\-]?(ctrl|control|blank)|empty)([_\-.\d]|$)",
    "positive_control_regex": r"(?i)(^|[_\-.])(pos|positive|mock|standard|std)([_\-.\d]|$)",
    # Reagent / kit contaminant genera (the "kitome"). Summed relative abundance
    # in the primary profiler. Environmental users: Bradyrhizobium,
    # Methylobacterium etc. are real soil/water taxa, so consider kitome_check: false.
    "kitome_check": True,
    "kitome_genera": [
        "Ralstonia", "Bradyrhizobium", "Burkholderia", "Delftia", "Methylobacterium",
        "Methylorubrum", "Sphingomonas", "Afipia", "Mesorhizobium", "Rhizobium",
        "Herbaspirillum", "Cupriavidus", "Stenotrophomonas", "Comamonas", "Variovorax",
        "Pelomonas", "Phyllobacterium", "Microbacterium", "Achromobacter", "Brevundimonas",
    ],
    # Controls
    "negative_reads_warn_fraction": 0.10,  # negative > 10% of median sample reads -> WARN on negative
    "min_fold_over_negative": 10,          # sample reads < 10x max negative reads -> WARN on sample
    "negative_similarity_warn": 0.5,       # 1 - Bray-Curtis to any negative >= 0.5 -> WARN
    "potential_blank_fraction": 0.05,      # undeclared sample < 5% of batch median reads -> WARN
    # Batch outliers (robust z = 0.6745 * (x - median) / MAD)
    "outlier_check": True,
    "outlier_mad_z": 3.5,
    "outlier_min_samples": 8,
    # Contigs shorter than this are ignored for assembly statistics
    "assembly_min_contig_len": 500,
    # Above this many samples, figures switch from per-sample bars to distributions
    "max_samples_bar_plot": 60,
    # Thresholds. Keys match metric names; generic keys (species_richness,
    # unclassified_pct, r1_r2_match) apply to every profiler / stage.
    "thresholds": {
        "raw_read_pairs":          {"fail_below": 100000},
        "final_read_pairs":        {"warn_below": 1000000, "fail_below": 100000},
        "fastp_reads_passed_pct":  {"warn_below": 80, "fail_below": 50},
        "clean_q30_pct":           {"warn_below": 80, "fail_below": 70},
        "duplication_pct":         {"warn_above": 30},
        "host_pct":                {"warn_above": 90},
        "spf_pct":                 {"warn_below": 30},
        "species_richness":        {"warn_below": 10, "fail_below": 1},
        "kraken2_unclassified_pct":   {"warn_above": 50},
        "metaphlan_unclassified_pct": {"warn_above": 80},
        "kitome_pct":              {"warn_above": 10},
        "bc_max":                  {"warn_above": 0.6},
        "asm_n50":                 {"warn_below": 1000},
        "nonpareil_coverage_pct":  {"warn_below": 50},
    },
}

# In environmental mode these defaults are relaxed unless the user sets them:
# no kit-contaminant check (soil/water genera overlap the list) and no
# Nonpareil coverage limit (complex communities rarely reach 50%).
ENVIRONMENTAL_DEFAULTS = {"kitome_check": False, "thresholds": {"nonpareil_coverage_pct": {}}}

PROFILER_ORDER = ["metaphlan", "sylph", "kraken2", "singlem"]
PROFILER_LABEL = {"metaphlan": "MetaPhlAn", "sylph": "Sylph", "kraken2": "Kraken2/Bracken",
                  "singlem": "SingleM"}

STATUS_RANK = {"INFO": -1, "PASS": 0, "WARN": 1, "FAIL": 2}
STATUS_COLOUR = {"PASS": "#1b6e2f", "WARN": "#a85a00", "FAIL": "#b3261e"}
BAR_COLOUR = {"PASS": "#4c6e9e", "WARN": "#d08c1f", "FAIL": "#b3261e"}
INK = "#000000"
MUTED = "#555555"
RULE = "#000000"
STRIPE = "#f2f2f2"
TYPE_LABEL = {("sample", "default"): "sample",
              ("negative", "file"): "negative control", ("positive", "file"): "positive control",
              ("sample", "file"): "sample",
              ("negative", "name"): "possible negative", ("positive", "name"): "possible positive"}


# ─────────────────────────────────────────────────────────────────────────────
# Metric catalogue: key -> (label, group, kind, description)
# kind: int, pct, float, bool, mb
# ─────────────────────────────────────────────────────────────────────────────
CUSTOM_HOST_GROUP = "Host removal (custom depletion, Deacon)"
GROUP_ORDER = ["Reads & trimming (fastp)", "Host removal (NoHuman)", CUSTOM_HOST_GROUP,
               "Sequencing coverage (Nonpareil)",
               "Microbial fraction (SingleM)",
               "Taxonomic profiling", "Contamination & controls", "Profiler concordance",
               "Assembly (metaSPAdes)"]


def metric_catalogue(profilers_run, host_run=True, host_tool="nohuman"):
    cat = {
        "raw_read_pairs": ("Raw read pairs", "Reads & trimming (fastp)", "int",
                           "Read pairs in the raw FASTQ (FastQC total sequences, R1)."),
        "raw_r1_r2_match": ("Raw R1/R2 match", "Reads & trimming (fastp)", "bool",
                            "R1 and R2 raw files contain the same number of reads."),
        "raw_q30_pct": ("Raw Q30 (%)", "Reads & trimming (fastp)", "pct",
                        "Percentage of raw bases with quality >= 30 (fastp, R1+R2)."),
        "fastp_reads_passed_pct": ("Reads passing fastp (%)", "Reads & trimming (fastp)", "pct",
                                   "Percentage of reads kept by fastp filtering."),
        "clean_read_pairs": ("Read pairs after fastp", "Reads & trimming (fastp)", "int",
                             "Read pairs after fastp trimming and filtering."),
        "clean_q30_pct": ("Q30 after fastp (%)", "Reads & trimming (fastp)", "pct",
                          "Percentage of bases with quality >= 30 after fastp (R1+R2)."),
        "duplication_pct": ("Duplication (%)", "Reads & trimming (fastp)", "pct",
                            "fastp estimated duplication rate."),
        "clean_r1_r2_match": ("fastp R1/R2 match", "Reads & trimming (fastp)", "bool",
                              "R1 and R2 after fastp contain the same number of reads."),
        "host_pct": ("Host reads (%)", "Host removal (NoHuman)", "pct",
                     "Percentage of reads classified as human by NoHuman."),
        "host_removed_read_pairs": ("Read pairs after host removal", "Host removal (NoHuman)", "int",
                                    "Read pairs remaining after NoHuman."),
        "host_removed_r1_r2_match": ("Host-removed R1/R2 match", "Host removal (NoHuman)", "bool",
                                     "R1 and R2 after host removal contain the same number of reads."),
        "final_read_pairs": (
            "Read pairs after host removal" if host_run else "Read pairs after fastp",
            "Host removal (NoHuman)" if host_run else "Reads & trimming (fastp)", "int",
            "Read pairs passed on to the profilers and assembler (after host removal when NoHuman "
            "is run, otherwise after fastp). This is the main read-depth gate."),
        "nonpareil_coverage_pct": ("Nonpareil coverage (%)", "Sequencing coverage (Nonpareil)", "pct",
                                   "Estimated fraction of the community's sequence diversity that was "
                                   "sequenced (Nonpareil C)."),
        "nonpareil_diversity": ("Nonpareil diversity (Nd)", "Sequencing coverage (Nonpareil)", "float",
                                "Nonpareil sequence diversity index."),
        "nonpareil_lrstar_gbp": ("Gbp for 95% coverage", "Sequencing coverage (Nonpareil)", "float",
                                 "Sequencing effort Nonpareil estimates is needed for ~95% coverage."),
        "spf_pct": ("Microbial fraction (%)", "Microbial fraction (SingleM)", "pct",
                    "SingleM prokaryotic fraction: estimated % of reads that are bacterial/archaeal."),
        "kitome_pct": ("Kit contaminants (%)", "Contamination & controls", "pct",
                       "Summed relative abundance of common reagent-contaminant genera "
                       "in the primary profiler."),
        "max_similarity_to_negative": ("Max similarity to a negative", "Contamination & controls", "float",
                                       "1 - Bray-Curtis (genus level) to the most similar negative control."),
        "bc_max": ("Max profiler disagreement (BC)", "Profiler concordance", "float",
                   "Largest genus-level Bray-Curtis dissimilarity between any two profilers "
                   "(0 = identical, 1 = nothing shared)."),
        "asm_contigs": ("Contigs", "Assembly (metaSPAdes)", "int", "Number of contigs >= minimum length."),
        "asm_total_mb": ("Assembly size (Mb)", "Assembly (metaSPAdes)", "mb",
                         "Total length of contigs >= minimum length."),
        "asm_n50": ("N50 (bp)", "Assembly (metaSPAdes)", "int", "Contig N50."),
        "asm_largest": ("Largest contig (bp)", "Assembly (metaSPAdes)", "int", "Longest contig."),
    }
    for p in profilers_run:
        lab = PROFILER_LABEL[p]
        cat[f"{p}_species_richness"] = (f"{lab} species", "Taxonomic profiling", "int",
                                        f"Species detected by {lab} above the minimum abundance.")
        if p in ("kraken2", "metaphlan"):
            cat[f"{p}_unclassified_pct"] = (f"{lab} unclassified (%)", "Taxonomic profiling", "pct",
                                            f"Percentage of reads {lab} could not assign.")
    for i, a in enumerate(profilers_run):
        for b in profilers_run[i + 1:]:
            cat[f"bc_{a}_vs_{b}"] = (f"BC {PROFILER_LABEL[a]} vs {PROFILER_LABEL[b]}",
                                     "Profiler concordance", "float",
                                     f"Genus-level Bray-Curtis between {PROFILER_LABEL[a]} "
                                     f"and {PROFILER_LABEL[b]}.")
    if host_tool == "custom":
        # host_removal: custom - Deacon removed reads matching the user's list
        g = CUSTOM_HOST_GROUP
        cat["host_pct"] = ("Reads removed (%)", g, "pct",
                           "Percentage of reads removed by Deacon because they matched the custom "
                           "depletion list (see the Custom depletion section).")
        cat["host_removed_read_pairs"] = ("Read pairs after depletion", g, "int",
                                          "Read pairs remaining after custom depletion.")
        cat["host_removed_r1_r2_match"] = ("Depleted R1/R2 match", g, "bool",
                                           "R1 and R2 after custom depletion contain the same number "
                                           "of reads.")
        cat["final_read_pairs"] = ("Read pairs after depletion", g, "int",
                                   "Read pairs passed on to the profilers and assembler, after custom "
                                   "depletion with Deacon. This is the main read-depth gate.")
    # These duplicate final_read_pairs, which is the one that is graded and shown
    cat.pop("host_removed_read_pairs" if host_run else "clean_read_pairs", None)
    if not host_run:
        cat.pop("host_removed_read_pairs", None)
    # Stable order: by group, then catalogue order within the group
    keys = sorted(cat, key=lambda k: (GROUP_ORDER.index(cat[k][1]), list(cat).index(k)))
    return {k: cat[k] for k in keys}


# ─────────────────────────────────────────────────────────────────────────────
# Helpers
# ─────────────────────────────────────────────────────────────────────────────
def log(msg):
    print(f"[qc_report] {msg}", file=sys.stderr, flush=True)


def deep_merge(base, override):
    out = dict(base)
    for k, v in (override or {}).items():
        if isinstance(v, dict) and isinstance(out.get(k), dict):
            out[k] = deep_merge(out[k], v)
        else:
            out[k] = v
    return out


def to_float(x):
    try:
        if x is None:
            return np.nan
        s = str(x).strip().rstrip("%").replace(",", "")
        if s in ("", "NA", "nan", "-", "None"):
            return np.nan
        return float(s)
    except (TypeError, ValueError):
        return np.nan


def exists(p):
    return bool(p) and os.path.exists(p) and os.path.getsize(p) > 0


def normalise_genus(name):
    """Make genus names comparable across NCBI (Kraken2/MetaPhlAn) and GTDB (Sylph/SingleM)."""
    if name is None:
        return None
    g = str(name).strip()
    g = re.sub(r"^[a-z]__", "", g)
    g = g.strip("[]")
    g = re.sub(r"_[A-Z]+$", "", g)      # GTDB suffixes: Bacteroides_H -> Bacteroides
    g = g.replace("Candidatus ", "")
    return g or None


def bray_curtis(a, b):
    """Bray-Curtis between two relative-abundance Series (each renormalised to sum 1)."""
    if a is None or b is None or a.sum() <= 0 or b.sum() <= 0:
        return np.nan
    a = a / a.sum()
    b = b / b.sum()
    idx = a.index.union(b.index)
    a = a.reindex(idx, fill_value=0.0)
    b = b.reindex(idx, fill_value=0.0)
    return float(np.abs(a - b).sum() / (a + b).sum())


# ─────────────────────────────────────────────────────────────────────────────
# Parsers
# ─────────────────────────────────────────────────────────────────────────────
def parse_fastp_log(path):
    """Parse the summary fastp writes to stderr (captured in logs/fastp/{sample}.log)."""
    out = {}
    if not exists(path):
        return out
    section = None
    blocks = {}
    with open(path, errors="replace") as fh:
        for line in fh:
            line = line.strip()
            m = re.match(r"^(Read[12]) (before|after) filtering:$", line)
            if m:
                section = f"{m.group(1)}_{m.group(2)}"
                blocks[section] = {}
                continue
            if line.startswith("Filtering result:"):
                section = "filter"
                blocks[section] = {}
                continue
            m = re.match(r"^Duplication rate.*?:\s*([\d.]+)%", line)
            if m:
                out["duplication_pct"] = float(m.group(1))
                continue
            if section and ":" in line:
                k, v = line.split(":", 1)
                k = k.strip().lower()
                num = re.match(r"\s*([\d.]+)", v)
                if num:
                    blocks[section][k] = float(num.group(1))
            elif not line:
                section = None

    def get(sec, key):
        return blocks.get(sec, {}).get(key, np.nan)

    r1b, r2b = get("Read1_before", "total reads"), get("Read2_before", "total reads")
    r1a, r2a = get("Read1_after", "total reads"), get("Read2_after", "total reads")
    out["fastp_raw_r1"], out["fastp_raw_r2"] = r1b, r2b
    out["fastp_clean_r1"], out["fastp_clean_r2"] = r1a, r2a

    def q30(stage):
        b = get(f"Read1_{stage}", "total bases") + get(f"Read2_{stage}", "total bases")
        q = get(f"Read1_{stage}", "q30 bases") + get(f"Read2_{stage}", "q30 bases")
        return 100.0 * q / b if b and not np.isnan(b) and b > 0 else np.nan

    out["raw_q30_pct"] = q30("before")
    out["clean_q30_pct"] = q30("after")
    passed = get("filter", "reads passed filter")
    total = r1b + r2b
    if total and not np.isnan(total) and total > 0 and not np.isnan(passed):
        out["fastp_reads_passed_pct"] = 100.0 * passed / total
    return out


def fastqc_total_sequences(zip_path):
    if not exists(zip_path):
        return np.nan
    try:
        with zipfile.ZipFile(zip_path) as zf:
            name = next((n for n in zf.namelist() if n.endswith("fastqc_data.txt")), None)
            if name is None:
                return np.nan
            for raw in zf.read(name).decode(errors="replace").splitlines():
                if raw.startswith("Total Sequences"):
                    return float(raw.split("\t")[1])
    except (zipfile.BadZipFile, OSError, ValueError, IndexError):
        pass
    return np.nan


def parse_nohuman_summary(path):
    if not exists(path):
        return {}
    df = pd.read_csv(path, sep="\t", dtype=str)
    out = {}
    for _, r in df.iterrows():
        out[str(r.get("sample"))] = {
            "host_pct": to_float(r.get("human_percent")),
            "nohuman_nonhuman_reads": to_float(r.get("nonhuman_reads")),
        }
    return out


def parse_custom_depletion_summary(path):
    """custom_depletion_summary.tsv: sample, total_reads, removed_reads, removed_percent, kept_reads."""
    if not exists(path):
        return {}
    df = pd.read_csv(path, sep="\t", dtype=str)
    out = {}
    for _, r in df.iterrows():
        kept = to_float(r.get("kept_reads"))
        out[str(r.get("sample"))] = {
            "removed_pct": to_float(r.get("removed_percent")),
            # Deacon counts R1 and R2 reads separately
            "kept_pairs": kept / 2 if not np.isnan(kept) else np.nan,
        }
    return out


def read_custom_depletion_manifest(path):
    """item, type, source, description, minimizers (last row = the combined index)."""
    if not path or not exists(path):
        return pd.DataFrame()
    return pd.read_csv(path, sep="\t", dtype=str).fillna("")


def parse_mpa_style(path, min_pct):
    """MetaPhlAn profile or sylph-tax taxprof (MetaPhlAn-style clade table).

    Returns dict(genus=Series, species_richness=int, unclassified_pct=float).
    """
    res = {"genus": None, "species_richness": np.nan, "unclassified_pct": np.nan}
    if not exists(path):
        return res
    header, rows = None, []
    with open(path, errors="replace") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line.strip():
                continue
            stripped = line.lstrip("#")
            if "clade_name" in stripped.split("\t")[0]:
                header = [h.strip() for h in stripped.split("\t")]
                continue
            if line.startswith("#"):
                continue
            rows.append(line.split("\t"))
    if not rows:
        res["species_richness"] = 0
        return res
    ab_idx = 1
    if header:
        for i, h in enumerate(header):
            if h.lower() in ("relative_abundance", "taxonomic_abundance"):
                ab_idx = i
                break
    genus, species = {}, {}
    for r in rows:
        if len(r) <= ab_idx:
            continue
        clade, ab = r[0], to_float(r[ab_idx])
        if np.isnan(ab):
            continue
        if clade.upper() == "UNCLASSIFIED":
            res["unclassified_pct"] = ab
            continue
        last = clade.split("|")[-1]
        if last.startswith("g__"):
            g = normalise_genus(last)
            if g:
                genus[g] = genus.get(g, 0.0) + ab
        elif last.startswith("s__"):
            species[last] = ab
    s = pd.Series(species, dtype=float)
    tot = s.sum()
    res["species_richness"] = int((100 * s / tot >= min_pct).sum()) if tot > 0 else 0
    res["genus"] = pd.Series(genus, dtype=float) if genus else None
    return res


def parse_kraken2_report(path):
    res = {"genus": None, "species": None, "unclassified_pct": np.nan}
    if not exists(path):
        return res
    genus, species = {}, {}
    with open(path, errors="replace") as fh:
        for line in fh:
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 6:
                continue
            pct, clade_reads, rank, name = parts[0], parts[1], parts[3].strip(), parts[-1].strip()
            if rank == "U":
                res["unclassified_pct"] = to_float(pct)
            elif rank == "G":
                g = normalise_genus(name)
                if g:
                    genus[g] = genus.get(g, 0.0) + to_float(clade_reads)
            elif rank == "S":
                species[name] = to_float(clade_reads)
    if np.isnan(res["unclassified_pct"]):
        res["unclassified_pct"] = 0.0
    res["genus"] = pd.Series(genus, dtype=float) if genus else None
    res["species"] = pd.Series(species, dtype=float) if species else None
    return res


def parse_bracken(path):
    if not exists(path):
        return None
    df = pd.read_csv(path, sep="\t")
    if "taxonomy_lvl" not in df.columns or "new_est_reads" not in df.columns:
        return None
    df = df[df["taxonomy_lvl"].astype(str).str.upper() == "S"]
    if df.empty:
        return None
    return pd.Series(df["new_est_reads"].values, index=df["name"].values, dtype=float)


def parse_singlem_profile(path, min_pct):
    """SingleM condensed profile: sample, coverage, taxonomy (coverage assigned at that level)."""
    res = {"genus": None, "species_richness": np.nan}
    if not exists(path):
        return res
    df = pd.read_csv(path, sep="\t", dtype=str)
    if "coverage" not in df.columns or "taxonomy" not in df.columns:
        return res
    df["coverage"] = df["coverage"].map(to_float).fillna(0.0)
    total = df["coverage"].sum()
    genus, species = {}, {}
    for tax, cov in zip(df["taxonomy"], df["coverage"]):
        levels = [t.strip() for t in str(tax).split(";")]
        g = next((normalise_genus(t) for t in levels if t.startswith("g__")), None)
        if g:
            genus[g] = genus.get(g, 0.0) + cov
        s = next((t for t in levels if t.startswith("s__")), None)
        if s:
            species[s] = species.get(s, 0.0) + cov
    if total > 0:
        res["species_richness"] = int(sum(1 for v in species.values() if 100 * v / total >= min_pct))
    else:
        res["species_richness"] = 0
    res["genus"] = pd.Series(genus, dtype=float) if genus else None
    return res


def parse_spf(path):
    if not exists(path):
        return np.nan
    df = pd.read_csv(path, sep="\t", dtype=str)
    col = next((c for c in df.columns if c.strip().lower() == "read_fraction"), None)
    if col is None or df.empty:
        return np.nan
    return to_float(df[col].iloc[0])


def parse_nonpareil_summary(path):
    """nonpareil_summary.tsv from nonpareil_report.R: sample, kappa, C, LR, modelR, LRstar, diversity."""
    if not exists(path):
        return {}
    df = pd.read_csv(path, sep="\t", dtype=str)
    cols = {c.lower(): c for c in df.columns}
    scol = cols.get("sample", df.columns[0])
    ccol = cols.get("c") or cols.get("coverage")
    out = {}
    for _, r in df.iterrows():
        cov = to_float(r[ccol]) if ccol else np.nan
        if not np.isnan(cov) and cov <= 1.0:
            cov *= 100.0
        lrs = to_float(r[cols["lrstar"]]) if "lrstar" in cols else np.nan
        out[str(r[scol])] = {
            "nonpareil_coverage_pct": cov,
            "nonpareil_diversity": to_float(r[cols["diversity"]]) if "diversity" in cols else np.nan,
            "nonpareil_lrstar_gbp": lrs / 1e9 if not np.isnan(lrs) else np.nan,
        }
    return out


def read_skip_markers(skip_dir):
    """Per-sample skip markers written by Workflow/scripts/guards.sh: tool, sample, reason."""
    out = {}
    if not skip_dir or not os.path.isdir(skip_dir):
        return out
    for name in sorted(os.listdir(skip_dir)):
        if not name.endswith(".tsv") or name == "skipped_samples.tsv":
            continue
        try:
            with open(os.path.join(skip_dir, name)) as fh:
                for line in fh:
                    parts = line.rstrip("\n").split("\t")
                    if len(parts) >= 3 and parts[0] != "tool":
                        out.setdefault(parts[1], []).append((parts[0], parts[2]))
        except OSError:
            pass
    return out


def assembly_stats(path, min_len):
    if not exists(path):
        return {}
    lengths, cur = [], 0
    with open(path, errors="replace") as fh:
        for line in fh:
            if line.startswith(">"):
                if cur:
                    lengths.append(cur)
                cur = 0
            else:
                cur += len(line.strip())
    if cur:
        lengths.append(cur)
    lengths = sorted((l for l in lengths if l >= min_len), reverse=True)
    if not lengths:
        return {"asm_contigs": 0, "asm_total_mb": 0.0, "asm_n50": 0, "asm_largest": 0}
    total = sum(lengths)
    acc, n50 = 0, 0
    for l in lengths:
        acc += l
        if acc >= total / 2:
            n50 = l
            break
    return {"asm_contigs": len(lengths), "asm_total_mb": total / 1e6,
            "asm_n50": n50, "asm_largest": lengths[0]}


# ─────────────────────────────────────────────────────────────────────────────
# Sample types (sample / negative / positive)
# ─────────────────────────────────────────────────────────────────────────────
def assign_sample_types(samples, settings):
    types = {s: "sample" for s in samples}
    source = {s: "default" for s in samples}
    neg_re = settings.get("negative_control_regex") or ""
    pos_re = settings.get("positive_control_regex") or ""
    for s in samples:
        if neg_re and re.search(neg_re, s):
            types[s], source[s] = "negative", "name"
        elif pos_re and re.search(pos_re, s):
            types[s], source[s] = "positive", "name"
    path = settings.get("sample_types") or ""
    if path:
        if exists(path):
            df = pd.read_csv(path, sep="\t", dtype=str, comment="#")
            cols = [c.lower() for c in df.columns]
            df.columns = cols
            scol = "sample" if "sample" in cols else cols[0]
            tcol = "type" if "type" in cols else cols[1]
            for _, r in df.iterrows():
                s, t = str(r[scol]).strip(), str(r[tcol]).strip().lower()
                t = {"neg": "negative", "blank": "negative", "pos": "positive",
                     "control": "negative"}.get(t, t)
                if s in types and t in ("sample", "negative", "positive"):
                    types[s], source[s] = t, "file"
        else:
            log(f"sample_types file not found: {path} (ignored)")
    return types, source


# ─────────────────────────────────────────────────────────────────────────────
# Collect metrics
# ─────────────────────────────────────────────────────────────────────────────
def collect(sources, settings, samples):
    min_pct = float(settings["min_abundance_pct"])
    rows = {s: {} for s in samples}
    genus_profiles = {}  # profiler -> sample -> Series
    profilers_run = [p for p in PROFILER_ORDER
                     if p in sources or (p == "kraken2" and "kraken2_report" in sources)]

    # fastp
    for s, p in sources.get("fastp_log", {}).items():
        fp = parse_fastp_log(p)
        r = rows.setdefault(s, {})
        for k in ("raw_q30_pct", "clean_q30_pct", "fastp_reads_passed_pct", "duplication_pct"):
            if k in fp:
                r[k] = fp[k]
        r["_fastp"] = fp

    # FastQC read counts at each stage (independent of the tool logs)
    stage_cols = {"fastqc_raw": ("raw_read_pairs", "raw_r1_r2_match"),
                  "fastqc_clean": ("clean_read_pairs", "clean_r1_r2_match"),
                  "fastqc_host_removed": ("host_removed_read_pairs", "host_removed_r1_r2_match")}
    for src, (count_col, match_col) in stage_cols.items():
        for s, pair in sources.get(src, {}).items():
            r1, r2 = (fastqc_total_sequences(pair[0]), fastqc_total_sequences(pair[1]))
            r = rows.setdefault(s, {})
            r[count_col] = r1
            r[match_col] = (r1 == r2) if not (np.isnan(r1) or np.isnan(r2)) else np.nan

    # Fall back to fastp's own counts when FastQC zips are missing
    for s, r in rows.items():
        fp = r.pop("_fastp", {})
        if np.isnan(r.get("raw_read_pairs", np.nan)) and "fastp_raw_r1" in fp:
            r["raw_read_pairs"] = fp["fastp_raw_r1"]
            if np.isnan(r.get("raw_r1_r2_match", np.nan)) and not np.isnan(fp["fastp_raw_r2"]):
                r["raw_r1_r2_match"] = fp["fastp_raw_r1"] == fp["fastp_raw_r2"]
        if np.isnan(r.get("clean_read_pairs", np.nan)) and "fastp_clean_r1" in fp:
            r["clean_read_pairs"] = fp["fastp_clean_r1"]
            if np.isnan(r.get("clean_r1_r2_match", np.nan)) and not np.isnan(fp["fastp_clean_r2"]):
                r["clean_r1_r2_match"] = fp["fastp_clean_r1"] == fp["fastp_clean_r2"]

    # NoHuman
    host_run = ("fastqc_host_removed" in sources or "nohuman_summary" in sources
                or "custom_depletion_summary" in sources)
    if "nohuman_summary" in sources:
        nh = parse_nohuman_summary(next(iter(sources["nohuman_summary"].values())))
        for s in samples:
            if s in nh:
                rows[s]["host_pct"] = nh[s]["host_pct"]
                if np.isnan(rows[s].get("host_removed_read_pairs", np.nan)):
                    rows[s]["host_removed_read_pairs"] = nh[s]["nohuman_nonhuman_reads"]

    # Custom depletion (Deacon)
    if "custom_depletion_summary" in sources:
        cd = parse_custom_depletion_summary(next(iter(sources["custom_depletion_summary"].values())))
        for s in samples:
            if s in cd:
                rows[s]["host_pct"] = cd[s]["removed_pct"]
                if np.isnan(rows[s].get("host_removed_read_pairs", np.nan)):
                    rows[s]["host_removed_read_pairs"] = cd[s]["kept_pairs"]

    # Reads available for analysis (none when the run started from assemblies)
    read_sources = ("fastp_log", "fastqc_raw", "fastqc_clean", "fastqc_host_removed", "nohuman_summary",
                    "custom_depletion_summary")
    for s, r in rows.items():
        if not any(k in sources for k in read_sources):
            break
        r["final_read_pairs"] = r.get("host_removed_read_pairs", np.nan) if host_run \
            else r.get("clean_read_pairs", np.nan)

    # Nonpareil coverage
    if "nonpareil" in sources:
        npo = parse_nonpareil_summary(next(iter(sources["nonpareil"].values())))
        for s in samples:
            rows[s].update(npo.get(s, {"nonpareil_coverage_pct": np.nan}))

    # SingleM microbial fraction
    for s, p in sources.get("singlem_spf", {}).items():
        rows[s]["spf_pct"] = parse_spf(p)

    # Profilers
    for prof in ("metaphlan", "sylph"):
        if prof in sources:
            genus_profiles[prof] = {}
            for s, p in sources[prof].items():
                res = parse_mpa_style(p, min_pct)
                rows[s][f"{prof}_species_richness"] = res["species_richness"]
                if prof == "metaphlan":
                    rows[s]["metaphlan_unclassified_pct"] = res["unclassified_pct"]
                genus_profiles[prof][s] = res["genus"]
    if "kraken2_report" in sources:
        genus_profiles["kraken2"] = {}
        for s, p in sources["kraken2_report"].items():
            res = parse_kraken2_report(p)
            rows[s]["kraken2_unclassified_pct"] = res["unclassified_pct"]
            sp = parse_bracken(sources.get("bracken", {}).get(s)) if "bracken" in sources else None
            if sp is None:
                sp = res["species"]
            if sp is not None and sp.sum() > 0:
                rows[s]["kraken2_species_richness"] = int((100 * sp / sp.sum() >= min_pct).sum())
            else:
                rows[s]["kraken2_species_richness"] = 0 if exists(p) else np.nan
            genus_profiles["kraken2"][s] = res["genus"]
    if "singlem" in sources:
        genus_profiles["singlem"] = {}
        for s, p in sources["singlem"].items():
            res = parse_singlem_profile(p, min_pct)
            rows[s]["singlem_species_richness"] = res["species_richness"]
            genus_profiles["singlem"][s] = res["genus"]

    # Profiler concordance
    conc_rows = []
    if len(profilers_run) >= 2:
        for s in samples:
            vals = []
            for i, a in enumerate(profilers_run):
                for b in profilers_run[i + 1:]:
                    bc = bray_curtis(genus_profiles[a].get(s), genus_profiles[b].get(s))
                    rows[s][f"bc_{a}_vs_{b}"] = bc
                    conc_rows.append({"sample": s, "profiler_a": PROFILER_LABEL[a],
                                      "profiler_b": PROFILER_LABEL[b], "bray_curtis_genus": bc})
                    if not np.isnan(bc):
                        vals.append(bc)
            rows[s]["bc_max"] = max(vals) if vals else np.nan

    # Assembly
    for s, p in sources.get("assembly", {}).items():
        rows[s].update(assembly_stats(p, int(settings["assembly_min_contig_len"])))

    df = pd.DataFrame.from_dict(rows, orient="index").reindex(samples)
    df.index.name = "sample"
    return df, genus_profiles, profilers_run, pd.DataFrame(conc_rows), host_run


# ─────────────────────────────────────────────────────────────────────────────
# Evaluation
# ─────────────────────────────────────────────────────────────────────────────
def threshold_for(metric, thresholds):
    if metric in thresholds:
        return thresholds[metric]
    for generic in ("species_richness", "unclassified_pct", "r1_r2_match"):
        if metric.endswith(generic) and generic in thresholds:
            return thresholds[generic]
    return None


def fmt_num(v, kind="float"):
    if v is None or (isinstance(v, float) and np.isnan(v)):
        return "NA"
    if kind == "bool":
        return "yes" if bool(v) else "NO"
    if kind == "int":
        return f"{int(round(v)):,}"
    if kind == "pct":
        return f"{v:.1f}"
    if kind == "mb":
        return f"{v:.1f}"
    if abs(v) >= 1000:
        return f"{v:,.0f}"
    return f"{v:.2f}"


def evaluate(df, cat, types, type_source, settings, genus_profiles, primary, skips):
    thr = settings["thresholds"]
    status = {s: "PASS" for s in df.index}
    reasons = {s: [] for s in df.index}

    def flag(s, level, msg):
        reasons[s].append(f"{level}: {msg}")
        if STATUS_RANK[level] > STATUS_RANK[status[s]]:
            status[s] = level

    # Controls identified from the sample name only: say so, and check the data agrees
    bio_reads = df.loc[[s for s in df.index if types[s] == "sample"], "final_read_pairs"] \
        if "final_read_pairs" in df.columns else pd.Series(dtype=float)
    med_reads = bio_reads.median() if len(bio_reads) else np.nan
    for s in df.index:
        if type_source[s] != "name":
            continue
        kind = "negative" if types[s] == "negative" else "positive"
        flag(s, "INFO", f"Treated as a {kind} control because its name matches the {kind}-control "
                        f"pattern; list it in the sample_types file to confirm")
        v = df.loc[s, "final_read_pairs"] if "final_read_pairs" in df.columns else np.nan
        if kind == "negative" and not np.isnan(v) and not np.isnan(med_reads) and med_reads > 0 \
                and v >= 0.5 * med_reads:
            flag(s, "WARN", f"Named like a negative control but has {100 * v / med_reads:.0f}% of the "
                            f"median sample read depth: check the label")

    # Steps skipped for lack of data (guards.sh markers)
    for s in df.index:
        for tool, reason in skips.get(s, []):
            flag(s, "INFO" if types[s] == "negative" else "WARN", f"{tool} skipped: {reason}")

    # Kitome + similarity to negatives (need the primary genus profile)
    prim = genus_profiles.get(primary, {}) if primary else {}
    if primary and settings.get("kitome_check", True):
        kit = {normalise_genus(g) for g in settings.get("kitome_genera", [])}
        for s in df.index:
            g = prim.get(s)
            if g is not None and g.sum() > 0:
                df.loc[s, "kitome_pct"] = 100 * g[g.index.isin(kit)].sum() / g.sum()
            else:
                df.loc[s, "kitome_pct"] = np.nan
    negatives = [s for s in df.index if types[s] == "negative"]
    if primary and negatives:
        for s in df.index:
            if types[s] == "negative":
                continue
            sims = [1 - bray_curtis(prim.get(s), prim.get(n)) for n in negatives]
            sims = [x for x in sims if not np.isnan(x)]
            df.loc[s, "max_similarity_to_negative"] = max(sims) if sims else np.nan

    is_bio = [types[s] == "sample" for s in df.index]
    bio = df[is_bio] if any(is_bio) else df

    # Threshold checks (negatives are exempt: low reads are expected)
    for s in df.index:
        if types[s] == "negative":
            continue
        for metric in df.columns:
            if metric not in cat:
                continue
            label, _, kind, _ = cat[metric]
            v = df.loc[s, metric]
            if kind == "bool":
                if isinstance(v, (bool, np.bool_)) and not v:
                    flag(s, "FAIL", f"{label}: R1 and R2 read counts differ")
                continue
            t = threshold_for(metric, thr)
            if not t:
                continue
            if v is None or (isinstance(v, float) and np.isnan(v)):
                flag(s, "WARN", f"{label}: no value (output missing or unparsable)")
                continue
            v = float(v)
            if "fail_below" in t and v < t["fail_below"]:
                flag(s, "FAIL", f"{label} {fmt_num(v, kind)} < {fmt_num(t['fail_below'], kind)}")
            elif "warn_below" in t and v < t["warn_below"]:
                flag(s, "WARN", f"{label} {fmt_num(v, kind)} < {fmt_num(t['warn_below'], kind)}")
            if "fail_above" in t and v > t["fail_above"]:
                flag(s, "FAIL", f"{label} {fmt_num(v, kind)} > {fmt_num(t['fail_above'], kind)}")
            elif "warn_above" in t and v > t["warn_above"]:
                flag(s, "WARN", f"{label} {fmt_num(v, kind)} > {fmt_num(t['warn_above'], kind)}")

    # Controls
    if "final_read_pairs" in df.columns:
        med = bio["final_read_pairs"].median()
        neg_reads = df.loc[negatives, "final_read_pairs"].dropna() if negatives else pd.Series(dtype=float)
        max_neg = neg_reads.max() if len(neg_reads) else np.nan
        for s in df.index:
            v = df.loc[s, "final_read_pairs"]
            if np.isnan(v):
                continue
            if types[s] == "negative":
                frac = float(settings["negative_reads_warn_fraction"])
                if not np.isnan(med) and med > 0 and v > frac * med:
                    flag(s, "WARN", f"Negative control has {fmt_num(v, 'int')} read pairs "
                                    f"({100 * v / med:.0f}% of the median sample): check for contamination")
                continue
            fold = float(settings["min_fold_over_negative"])
            if not np.isnan(max_neg) and max_neg > 0 and v < fold * max_neg:
                flag(s, "WARN", f"Only {v / max_neg:.1f}x the reads of the largest negative control "
                                f"(< {fold:g}x)")
            pb = float(settings["potential_blank_fraction"])
            if (types[s] == "sample" and not np.isnan(med) and med > 0 and v < pb * med
                    and len(bio) >= 3):
                flag(s, "WARN", f"Possible blank or failed library: {100 * v / med:.1f}% of the batch "
                                f"median read depth")
    if "kitome_pct" in df.columns:
        for s in df.index:
            if types[s] == "sample" and df.loc[s, "kitome_pct"] >= 50:
                flag(s, "WARN", "Profile dominated by reagent-contaminant genera: resembles a blank")
    if "max_similarity_to_negative" in df.columns:
        lim = float(settings["negative_similarity_warn"])
        for s in df.index:
            v = df.loc[s, "max_similarity_to_negative"]
            if types[s] != "negative" and not np.isnan(v) and v >= lim:
                flag(s, "WARN", f"Genus profile {100 * v:.0f}% similar to a negative control")

    # Batch outliers
    if settings.get("outlier_check", True) and len(bio) >= int(settings["outlier_min_samples"]):
        zlim = float(settings["outlier_mad_z"])
        # Only the direction that signals a problem is flagged
        cand = {"final_read_pairs": "low", "clean_q30_pct": "low", "fastp_reads_passed_pct": "low",
                "spf_pct": "low", "host_pct": "high", "kitome_pct": "high", "duplication_pct": "high"}
        if primary:
            cand[f"{primary}_species_richness"] = "low"
        for metric, direction in cand.items():
            if metric not in df.columns:
                continue
            x = bio[metric].astype(float)
            logscale = metric.endswith("read_pairs") or metric.endswith("richness")
            xt = np.log10(x.clip(lower=1)) if logscale else x
            med = xt.median()
            mad = (xt - med).abs().median()
            if not mad or np.isnan(mad):
                continue
            for s in bio.index:
                if np.isnan(xt[s]):
                    continue
                z = 0.6745 * (xt[s] - med) / mad
                if (direction == "low" and z < -zlim) or (direction == "high" and z > zlim):
                    flag(s, "WARN", f"{cat[metric][0]} is a batch outlier "
                                    f"({'high' if z > 0 else 'low'}, robust z = {z:.1f})")

    summary = pd.DataFrame({
        "sample": df.index,
        "sample_type": [TYPE_LABEL.get((types[s], type_source[s]), types[s]) for s in df.index],
        "status": [status[s] for s in df.index],
        "n_fail": [sum(r.startswith("FAIL") for r in reasons[s]) for s in df.index],
        "n_warn": [sum(r.startswith("WARN") for r in reasons[s]) for s in df.index],
        "n_info": [sum(r.startswith("INFO") for r in reasons[s]) for s in df.index],
        "reasons": ["; ".join(sorted(reasons[s], key=lambda r: -STATUS_RANK[r.split(":")[0]]))
                    for s in df.index],
    })
    return df, summary


def batch_statistics(df, cat, types):
    bio_idx = [s for s in df.index if types[s] == "sample"] or list(df.index)
    out = []
    for metric in [m for m in cat if m in df.columns]:
        label, group, kind, _ = cat[metric]
        col = df.loc[bio_idx, metric]
        if kind == "bool":
            vals = col.dropna()
            out.append({"metric": metric, "label": label, "group": group, "n": len(vals),
                        "mismatches": int((~vals.astype(bool)).sum())})
            continue
        x = col.astype(float).dropna()
        if x.empty:
            continue
        out.append({"metric": metric, "label": label, "group": group, "n": len(x),
                    "min": x.min(), "q1": x.quantile(0.25), "median": x.median(), "mean": x.mean(),
                    "q3": x.quantile(0.75), "max": x.max()})
    return pd.DataFrame(out)


# ─────────────────────────────────────────────────────────────────────────────
# PDF rendering
# ─────────────────────────────────────────────────────────────────────────────
PAGE = (11.69, 8.27)  # A4 landscape
plt.rcParams.update({"font.family": "DejaVu Sans", "axes.edgecolor": "#333333",
                     "axes.linewidth": 0.6, "xtick.color": "#333333", "ytick.color": "#333333"})


class Report:
    def __init__(self, path, run_info):
        self.pdf = PdfPages(path)
        self.run_info = run_info
        self.page_no = 0
        self.section_no = 0

    def section(self, name):
        self.section_no += 1
        return f"{self.section_no}. {name}"

    def new_page(self, title, subtitle=None):
        self.page_no += 1
        fig = plt.figure(figsize=PAGE)
        # Running header and footer
        fig.text(0.04, 0.965, "OpusTaxa QC report", fontsize=8, color=MUTED, va="top")
        fig.text(0.96, 0.965, self.run_info["date"], fontsize=8, color=MUTED, va="top", ha="right")
        fig.add_artist(plt.Line2D([0.04, 0.96], [0.945, 0.945], color="#999999", lw=0.5))
        fig.text(0.04, 0.92, title, fontsize=13, fontweight="bold", color=INK, va="top")
        if subtitle:
            fig.text(0.04, 0.885, subtitle, fontsize=8.5, color=MUTED, va="top")
        fig.text(0.5, 0.025, f"{self.page_no}", fontsize=8, color=MUTED, ha="center")
        return fig

    def save(self, fig):
        self.pdf.savefig(fig)
        plt.close(fig)

    def close(self):
        d = self.pdf.infodict()
        d["Title"] = "OpusTaxa QC report"
        d["Author"] = "OpusTaxa"
        d["Creator"] = "OpusTaxa qc_report.py"
        self.pdf.close()

    # Paginated table, ruled top / below header / bottom, light row striping
    def table(self, title, df, cols, subtitle=None, status_col=None, max_lines=30, font=7.5):
        """cols: list of (column, header, width_fraction, wrap_chars or None, align)."""
        rendered = []
        for _, r in df.iterrows():
            cells, nlines = [], 1
            for col, _, _, wrap, _ in cols:
                v = r[col]
                txt = "" if v is None or (isinstance(v, float) and np.isnan(v)) else str(v)
                if wrap and txt:
                    lines = []
                    for part in txt.split("; "):
                        lines.extend(textwrap.wrap(part, wrap) or [""])
                    txt = "\n".join(lines)
                    nlines = max(nlines, len(lines))
                cells.append(txt)
            rendered.append((cells, nlines))
        pad = 0.45
        pages, cur, used = [], [], 0.0
        for row in rendered:
            cost = row[1] + pad
            if cur and used + cost > max_lines:
                pages.append(cur)
                cur, used = [], 0.0
            cur.append(row)
            used += cost
        pages.append(cur)
        hdr_lines = max(h.count("\n") + 1 for _, h, _, _, _ in cols)
        for pi, page in enumerate(pages):
            t = title + (f" (continued, {pi + 1}/{len(pages)})" if pi else "")
            fig = self.new_page(t, subtitle if pi == 0 else None)
            ax = fig.add_axes([0.04, 0.06, 0.92, 0.78])
            ax.set_xlim(0, 1)
            ax.set_ylim(0, 1)
            ax.axis("off")
            lh = 1.0 / (max_lines + 1.5 + hdr_lines)
            xs = np.cumsum([0] + [c[2] for c in cols])
            y = 1.0
            ax.plot([0, 1], [y, y], color=RULE, lw=1.0)
            hh = (hdr_lines + 0.5) * lh
            for (col, hdr, w, _, align), x0 in zip(cols, xs):
                xt = x0 + (w - 0.006 if align == "right" else 0.006)
                ax.text(xt, y - hh + 0.25 * lh, hdr, ha=align, va="bottom", fontsize=font,
                        fontweight="bold", color=INK, linespacing=1.15)
            y -= hh
            ax.plot([0, 1], [y, y], color=RULE, lw=0.6)
            for ri, (cells, nl) in enumerate(page):
                h = (nl + pad) * lh
                if ri % 2 == 1:
                    ax.add_patch(Rectangle((0, y - h), 1, h, color=STRIPE, lw=0))
                for (col, _, w, _, align), x0, txt in zip(cols, xs, cells):
                    xt = x0 + (w - 0.006 if align == "right" else 0.006)
                    weight, colour = "normal", INK
                    if status_col and col == status_col and txt in STATUS_COLOUR:
                        weight, colour = "bold", STATUS_COLOUR[txt]
                    if txt == "NO":
                        weight, colour = "bold", STATUS_COLOUR["FAIL"]
                    ax.text(xt, y - 0.2 * lh, txt, ha=align, va="top", fontsize=font,
                            fontweight=weight, color=colour, linespacing=1.25)
                y -= h
            ax.plot([0, 1], [y, y], color=RULE, lw=1.0)
            self.save(fig)


START_LABELS = {
    "trimmed": "fastp-trimmed reads kept from an earlier run (fastp not re-run)",
    "host_removed": "host-removed reads kept from an earlier run (fastp and NoHuman not re-run)",
    "assembly": "assemblies kept from an earlier run (read-based checks not available)",
}


def overview_page(rep, summary, run_info, modules_run, modules_skipped, primary, environmental, kitome_on,
                  custom_depletion=None):
    fig = rep.new_page(rep.section("Summary"))
    counts = summary["status"].value_counts()
    ax = fig.add_axes([0.04, 0.08, 0.92, 0.78])
    ax.set_xlim(0, 1)
    ax.set_ylim(0, 1)
    ax.axis("off")

    def kv_block(y, heading, rows, key_w=0.22):
        ax.text(0, y, heading, fontsize=10.5, fontweight="bold", color=INK, va="top")
        y -= 0.05
        ax.plot([0, 1], [y + 0.012, y + 0.012], color="#999999", lw=0.5)
        for k, v in rows:
            wrapped = textwrap.fill(str(v), 120)
            ax.text(0, y, k, fontsize=9, color=MUTED, va="top")
            ax.text(key_w, y, wrapped, fontsize=9, color=INK, va="top", linespacing=1.35)
            y -= 0.04 * (wrapped.count("\n") + 1) + 0.008
        return y - 0.03

    lab = summary["sample_type"].value_counts()
    ctrl = [f"{int(lab[k])} {k}{'s' if lab[k] > 1 else ''}" for k in
            ("negative control", "possible negative", "positive control", "possible positive") if k in lab]
    run_rows = [("Report generated", run_info["date"]),
                ("Working directory", run_info["workdir"])]
    if run_info.get("version"):
        run_rows.append(("OpusTaxa version", run_info["version"]))
    if custom_depletion:
        mode = ("Environmental, with custom depletion (Deacon)" if environmental
                else "Custom depletion: reads removed with Deacon instead of NoHuman")
    else:
        mode = ("Environmental (no host removal)" if environmental
                else "Host-associated (host reads removed with NoHuman)")
    run_rows += [("Mode", mode)]
    if run_info.get("start_from", "raw") in START_LABELS:
        run_rows.append(("Started from", START_LABELS[run_info["start_from"]]))
    run_rows += [
                 ("Samples", f"{len(summary)} in total: {int(lab.get('sample', 0))} samples"
                             + (", " + ", ".join(ctrl) if ctrl else "")),
                 ("Modules reported", ", ".join(modules_run) or "none"),
                 ("Modules not run", ", ".join(modules_skipped) or "none")]
    if custom_depletion:
        man = custom_depletion.get("manifest_df")
        items = [] if man is None or man.empty else list(man["item"][man["item"] != "combined index"])
        run_rows.append(("Removed reads matching", ", ".join(items) or "see the Custom depletion section"))
    if primary:
        use = "kit-contaminant and negative-control comparisons" if kitome_on \
            else "negative-control comparisons"
        run_rows.append(("Reference profiler", f"{PROFILER_LABEL[primary]} (used for {use})"))
    y = kv_block(1.0, "Run", run_rows)

    y = kv_block(y, "Result", [
        ("PASS", f"{int(counts.get('PASS', 0))} sample(s): all checks within limits"),
        ("WARN", f"{int(counts.get('WARN', 0))} sample(s): at least one check outside its warning "
                 f"limit; review before use"),
        ("FAIL", f"{int(counts.get('FAIL', 0))} sample(s): at least one hard limit breached; exclude "
                 f"or re-sequence"),
    ])
    notes = ("Controls listed in the sample_types file are labelled 'negative control' / 'positive "
             "control'. Samples recognised only from their name are labelled 'possible negative' / "
             "'possible positive' and are noted in section 2. Negative controls are not graded against "
             "the sample limits. Limits are set under qc_report_settings in config.yaml and are listed "
             "in the metric definitions section.")
    ax.text(0, y, textwrap.fill(notes, 165), fontsize=8.5, color=MUTED, va="top", linespacing=1.4)
    rep.save(fig)


def value_status(v, t):
    """Status of one value against one threshold dict."""
    if t is None or v is None or (isinstance(v, float) and np.isnan(v)):
        return "PASS"
    if ("fail_below" in t and v < t["fail_below"]) or ("fail_above" in t and v > t["fail_above"]):
        return "FAIL"
    if ("warn_below" in t and v < t["warn_below"]) or ("warn_above" in t and v > t["warn_above"]):
        return "WARN"
    return "PASS"


CONTROL_COLOUR = "#b0b0b0"


def figure_pages(rep, df, summary, cat, settings, host_run):
    thr = settings["thresholds"]
    stype = dict(zip(summary["sample"], summary["sample_type"]))
    n = len(df)
    per_sample = n <= int(settings["max_samples_bar_plot"])
    specs = []

    stage_cols = [c for c in ("raw_read_pairs", "clean_read_pairs", "final_read_pairs")
                  if c in df.columns and df[c].notna().any()]
    if stage_cols:
        specs.append(("stages", stage_cols))
    for m in ["fastp_reads_passed_pct", "clean_q30_pct", "duplication_pct", "host_pct",
              "nonpareil_coverage_pct", "spf_pct"]:
        if m in df.columns and df[m].notna().any():
            specs.append(("metric", m))
    for m in [c for c in df.columns if c.endswith("_species_richness") or c.endswith("_unclassified_pct")]:
        if df[m].notna().any():
            specs.append(("metric", m))
    for m in ["kitome_pct", "max_similarity_to_negative", "bc_max", "asm_n50"]:
        if m in df.columns and df[m].notna().any():
            specs.append(("metric", m))

    def draw_metric(ax, m):
        label, _, kind, _ = cat[m]
        x = df[m].astype(float)
        t = threshold_for(m, thr) or {}
        if m == "max_similarity_to_negative":
            t = {"warn_above": float(settings["negative_similarity_warn"])}
        logy = m.endswith("read_pairs") or m == "asm_n50"
        if per_sample:
            cols = [CONTROL_COLOUR if stype[s] != "sample" else BAR_COLOUR[value_status(x[s], t)]
                    for s in df.index]
            ax.bar(range(n), x.fillna(0).values, color=cols, width=0.75)
            ax.set_xticks(range(n))
            ax.set_xticklabels(df.index, rotation=90, fontsize=max(4, 8 - n // 12))
            ax.set_xlim(-0.6, n - 0.4)
            for key, ls in (("warn_below", "--"), ("warn_above", "--"),
                            ("fail_below", ":"), ("fail_above", ":")):
                if key in t:
                    ax.axhline(t[key], color=STATUS_COLOUR["WARN" if key.startswith("warn") else "FAIL"],
                               ls=ls, lw=1)
        else:
            vals = x.dropna()
            if logy:
                vals = np.log10(vals.clip(lower=1))
            ax.hist(vals, bins=min(40, max(10, len(vals) // 5)), color=BAR_COLOUR["PASS"])
            for key, ls in (("warn_below", "--"), ("warn_above", "--"),
                            ("fail_below", ":"), ("fail_above", ":")):
                if key in t:
                    v = math.log10(t[key]) if logy and t[key] > 0 else t[key]
                    ax.axvline(v, color=STATUS_COLOUR["WARN" if key.startswith("warn") else "FAIL"],
                               ls=ls, lw=1)
            ax.set_xlabel(("log10 " if logy else "") + label, fontsize=8)
            ax.set_ylabel("Samples", fontsize=8)
            logy = False
        if logy:
            ax.set_yscale("log")
        ax.set_title(label, fontsize=9.5, loc="left", color=INK, fontweight="bold")
        ax.tick_params(axis="y", labelsize=7)
        ax.tick_params(axis="x", labelsize=7 if not per_sample else max(4, 8 - n // 12))
        for side in ("top", "right"):
            ax.spines[side].set_visible(False)

    def draw_stages(ax, cols_):
        names = {"raw_read_pairs": "Raw", "clean_read_pairs": "After fastp",
                 "final_read_pairs": "After host removal" if host_run else "After fastp"}
        shades = ["#c3cfdf", "#8aa0c0", "#4c6e9e"]
        if per_sample:
            w = 0.8 / len(cols_)
            for i, c in enumerate(cols_):
                ax.bar(np.arange(n) + (i - (len(cols_) - 1) / 2) * w, df[c].fillna(0).values,
                       width=w, color=shades[i], label=names[c])
            ax.set_xticks(range(n))
            ax.set_xticklabels(df.index, rotation=90, fontsize=max(4, 8 - n // 12))
            ax.set_xlim(-0.6, n - 0.4)
            ax.set_yscale("log")
            t = thr.get("final_read_pairs", {})
            for key, ls in (("warn_below", "--"), ("fail_below", ":")):
                if key in t:
                    ax.axhline(t[key], color=STATUS_COLOUR["WARN" if key.startswith("warn") else "FAIL"],
                               ls=ls, lw=1)
        else:
            data = [np.log10(df[c].dropna().clip(lower=1)) for c in cols_]
            ax.boxplot(data, tick_labels=[names[c] for c in cols_], widths=0.5)
            ax.set_ylabel("log10 read pairs", fontsize=8)
        ax.set_title("Read pairs at each stage", fontsize=9.5, loc="left", color=INK, fontweight="bold")
        if per_sample:
            ax.legend(fontsize=7, frameon=False, ncol=3, loc="lower right", bbox_to_anchor=(1.0, 1.0))
        ax.tick_params(axis="y", labelsize=7)
        for side in ("top", "right"):
            ax.spines[side].set_visible(False)

    per_page = 2 if per_sample and n > 25 else 4
    title = rep.section("Figures")
    note = ("Bar colour shows the result of that check: blue within limits, orange WARN, red FAIL, "
            "grey control sample. Dashed line: warning limit. Dotted line: fail limit."
            if per_sample else
            f"Distributions across {n} samples. Dashed line: warning limit. Dotted line: fail limit.")
    for i in range(0, len(specs), per_page):
        chunk = specs[i:i + per_page]
        fig = rep.new_page(title if i == 0 else title + " (continued)", note)
        rows_, cols_ = (2, 1) if per_page == 2 else (2, 2)
        for j, spec in enumerate(chunk):
            ax = fig.add_subplot(rows_, cols_, j + 1)
            if spec[0] == "stages":
                draw_stages(ax, spec[1])
            else:
                draw_metric(ax, spec[1])
        fig.subplots_adjust(left=0.07, right=0.97, top=0.82, bottom=0.12, hspace=0.75, wspace=0.2)
        rep.save(fig)


def notes_page(rep, df, cat, settings, primary):
    rows = []
    thr = settings["thresholds"]
    for m in [m for m in cat if m in df.columns]:
        label, group, kind, desc = cat[m]
        t = threshold_for(m, thr) or {}
        parts = []
        if kind == "bool":
            parts.append("FAIL if NO")
        for key, word in (("warn_below", "WARN <"), ("fail_below", "FAIL <"),
                          ("warn_above", "WARN >"), ("fail_above", "FAIL >")):
            if key in t:
                parts.append(f"{word} {fmt_num(t[key], kind)}")
        rows.append({"label": label, "desc": desc, "limits": ", ".join(parts) or "not graded"})
    extra = [
        {"label": "Species richness", "desc": f"Taxa below {settings['min_abundance_pct']}% relative "
                                              f"abundance are not counted.", "limits": ""},
        {"label": "Controls", "desc": "Negative controls are not graded against the sample limits. "
            f"WARN on a negative with more than {100 * settings['negative_reads_warn_fraction']:.0f}% of "
            f"the median sample read depth. WARN on a sample with fewer than "
            f"{settings['min_fold_over_negative']}x the reads of the largest negative, or with at least "
            f"{100 * settings['negative_similarity_warn']:.0f}% genus-level similarity (1 - Bray-Curtis) "
            f"to a negative.", "limits": ""},
        {"label": "Possible blanks", "desc": "WARN on a sample with less than "
            f"{100 * settings['potential_blank_fraction']:.0f}% of the batch median read depth.",
         "limits": ""},
        {"label": "Batch outliers", "desc": f"Robust z-score (median/MAD) beyond {settings['outlier_mad_z']} "
            f"in the problem direction, when there are at least {settings['outlier_min_samples']} samples.",
         "limits": ""},
        {"label": "Profiler comparison", "desc": "Bray-Curtis on genus-level profiles scaled to 100%. "
            "Kraken2 and MetaPhlAn use NCBI names and Sylph and SingleM use GTDB. GTDB suffixes are "
            "removed before comparing, but some disagreement is expected.", "limits": ""},
    ]
    if primary and settings.get("kitome_check", True):
        extra.append({"label": "Kit-contaminant genera", "desc": ", ".join(settings["kitome_genera"]),
                      "limits": ""})
    tdf = pd.DataFrame(rows + extra)
    rep.table(rep.section("Metric definitions and limits"), tdf,
              [("label", "Metric", 0.2, 34, "left"), ("desc", "Definition", 0.6, 110, "left"),
               ("limits", "Limits", 0.2, 34, "left")],
              subtitle="Limits are set under qc_report_settings in config.yaml.", max_lines=28)


def custom_depletion_page(rep, custom_depletion):
    """What the custom depletion index removes, and how it was applied."""
    man = custom_depletion.get("manifest_df")
    if man is None or man.empty:
        return
    tdf = man.copy()
    tdf["what"] = [(f"{d} ({s})" if d and s and s not in d else d or s)
                   for d, s in zip(tdf["description"], tdf["source"])]
    tdf["minimizers"] = [fmt_num(to_float(v), "int") if v else "" for v in tdf["minimizers"]]
    subtitle = (f"Deacon removes read pairs together: a pair was removed when it shared at least "
                f"{custom_depletion.get('abs_threshold', 2)} minimizers, and at least "
                f"{100 * float(custom_depletion.get('rel_threshold', 0.01)):g}% of its minimizers, with "
                f"the combined index (k=31, w=15). Removed reads were "
                f"{'kept in Data/CustomDepletion/removed/' if custom_depletion.get('keep_removed') else 'not kept'}.")
    rep.table(rep.section("Custom depletion"), tdf,
              [("item", "Item", 0.17, 28, "left"), ("type", "Type", 0.18, 30, "left"),
               ("what", "Sequence", 0.53, 92, "left"), ("minimizers", "Minimizers", 0.12, None, "right")],
              subtitle=subtitle, max_lines=28)


def versions_pages(rep, path):
    if not exists(path):
        return
    with open(path, errors="replace") as fh:
        lines = [l.rstrip("\n") for l in fh]
    per_page = 58
    title = rep.section("Software and database versions")
    for i in range(0, len(lines), per_page):
        fig = rep.new_page(title if i == 0 else title + " (continued)",
                           f"From {path}" if i == 0 else None)
        fig.text(0.04, 0.86, "\n".join(l[:170] for l in lines[i:i + per_page]), fontsize=6.6,
                 family="DejaVu Sans Mono", color=INK, va="top", linespacing=1.3)
        rep.save(fig)


def read_version(path):
    if not exists(path):
        return ""
    with open(path, errors="replace") as fh:
        for line in fh:
            m = re.search(r"OpusTaxa\s*(?:version)?\s*[:=]?\s*(v?\d+\.\d+[\w.\-+]*)", line, re.I)
            if m:
                return m.group(1)
    return ""


# ─────────────────────────────────────────────────────────────────────────────
# Main
# ─────────────────────────────────────────────────────────────────────────────
def main(sources, settings, outdir, outputs=None, workdir=None, environmental=False, skip_dir=None,
         versions=None, start_from="raw", custom_depletion=None):
    base = deep_merge(DEFAULTS, ENVIRONMENTAL_DEFAULTS) if environmental else DEFAULTS
    settings = deep_merge(base, settings or {})
    os.makedirs(outdir, exist_ok=True)
    outputs = outputs or {}
    out_pdf = outputs.get("pdf", os.path.join(outdir, "OpusTaxa_QC_report.pdf"))
    out_summary = outputs.get("summary", os.path.join(outdir, "qc_summary.tsv"))
    out_metrics = outputs.get("metrics", os.path.join(outdir, "qc_per_sample_metrics.tsv"))
    out_batch = outputs.get("batch", os.path.join(outdir, "qc_batch_statistics.tsv"))
    out_conc = outputs.get("concordance", os.path.join(outdir, "qc_profiler_concordance.tsv"))

    natural = lambda x: [int(t) if t.isdigit() else t.lower() for t in re.split(r"(\d+)", x)]
    samples = sorted({s for src in sources.values() for s in src if s != "_all"}, key=natural)
    log(f"{len(samples)} samples; sources: {', '.join(sources)}")
    types, type_source = assign_sample_types(samples, settings)
    skips = read_skip_markers(skip_dir)

    df, genus_profiles, profilers_run, conc, host_run = collect(sources, settings, samples)
    primary = settings.get("primary_profiler", "auto")
    if primary == "auto" or primary not in profilers_run:
        primary = profilers_run[0] if profilers_run else None
    host_tool = "custom" if "custom_depletion_summary" in sources else "nohuman"
    cat = metric_catalogue(profilers_run, host_run, host_tool)
    if custom_depletion:
        custom_depletion = dict(custom_depletion)
        custom_depletion["manifest_df"] = read_custom_depletion_manifest(custom_depletion.get("manifest"))

    df, summary = evaluate(df, cat, types, type_source, settings, genus_profiles, primary, skips)
    keep = [m for m in cat if m in df.columns and df[m].notna().any()]
    df = df[keep]
    stats = batch_statistics(df, cat, types)

    # ── TSV outputs ──────────────────────────────────────────────────────────
    summary.to_csv(out_summary, sep="\t", index=False)
    mdf = df.copy()
    mdf.insert(0, "sample_type", summary.set_index("sample").loc[mdf.index, "sample_type"].values)
    mdf.insert(1, "status", summary.set_index("sample").loc[mdf.index, "status"].values)
    mdf.to_csv(out_metrics, sep="\t", float_format="%.4g")
    stats.to_csv(out_batch, sep="\t", index=False, float_format="%.4g")
    if len(conc):
        conc.to_csv(out_conc, sep="\t", index=False, float_format="%.4f")
    else:
        pd.DataFrame(columns=["sample", "profiler_a", "profiler_b", "bray_curtis_genus"]).to_csv(
            out_conc, sep="\t", index=False)

    # ── PDF ──────────────────────────────────────────────────────────────────
    run_info = {"date": datetime.datetime.now().strftime("%Y-%m-%d %H:%M"),
                "workdir": workdir or os.getcwd(), "version": read_version(versions),
                "start_from": start_from}
    nohuman_run = host_run if start_from == "raw" else "nohuman_summary" in sources
    module_names = [("fastp", "fastp_log" in sources),
                    ("NoHuman", nohuman_run and host_tool == "nohuman"),
                    ("Nonpareil", "nonpareil" in sources),
                    ("SingleM microbial fraction", "singlem_spf" in sources)]
    module_names += [(PROFILER_LABEL[p], p in profilers_run) for p in PROFILER_ORDER]
    module_names += [("profiler comparison", len(profilers_run) >= 2),
                     ("Assembly (imported)" if start_from == "assembly" else "metaSPAdes",
                      "assembly" in sources)]
    if host_tool == "custom":
        module_names.insert(2, ("custom depletion (Deacon)", True))
    modules_run = [m for m, on in module_names if on]
    modules_skipped = [m for m, on in module_names if not on]
    if host_tool == "custom" and "NoHuman" in modules_skipped:
        modules_skipped[modules_skipped.index("NoHuman")] = "NoHuman (replaced by custom depletion)"
    elif environmental and "NoHuman" in modules_skipped:
        modules_skipped[modules_skipped.index("NoHuman")] = "NoHuman (environmental mode)"
    if start_from != "raw":
        earlier = "not re-run; this run started from kept files"
        modules_skipped = [f"{m} ({earlier})" if m in ("fastp", "NoHuman") else m
                           for m in modules_skipped]

    rep = Report(out_pdf, run_info)
    overview_page(rep, summary, run_info, modules_run, modules_skipped, primary, environmental,
                  bool(settings.get("kitome_check", True)), custom_depletion)

    order = summary.assign(r=summary["status"].map(STATUS_RANK), o=range(len(summary))).sort_values(
        ["r", "o"], ascending=[False, True])
    rep.table(rep.section("QC status by sample"), order,
              [("sample", "Sample", 0.19, 32, "left"), ("sample_type", "Type", 0.11, None, "left"),
               ("status", "Status", 0.06, None, "left"), ("reasons", "Reasons", 0.64, 118, "left")],
              subtitle="Sorted by status (FAIL, WARN, PASS). INFO lines are notes and do not affect status.",
              status_col="status")

    if not stats.empty:
        sd = stats.copy()
        kinds = {m: cat[m][2] for m in cat}
        for c in ("min", "q1", "median", "mean", "q3", "max"):
            if c in sd.columns:
                sd[c] = [fmt_num(v, kinds[m]) if kinds[m] != "bool" else ""
                         for m, v in zip(sd["metric"], sd[c])]
        sd["n"] = sd["n"].astype(int).astype(str)
        if "mismatches" in sd.columns:
            for i, r in sd.iterrows():
                if kinds[r["metric"]] == "bool":
                    sd.loc[i, "min"] = f"{int(r['mismatches'])} mismatched"
        sd = sd.fillna("")
        rep.table(rep.section("Batch statistics"), sd,
                  [("label", "Metric", 0.28, 45, "left"), ("n", "n", 0.06, None, "right"),
                   ("min", "Min", 0.11, None, "right"), ("q1", "Q1", 0.11, None, "right"),
                   ("median", "Median", 0.11, None, "right"), ("mean", "Mean", 0.11, None, "right"),
                   ("q3", "Q3", 0.11, None, "right"), ("max", "Max", 0.11, None, "right")],
                  subtitle="Samples only; controls excluded." if
                  any(t != "sample" for t in types.values()) else "All samples.")

    groups = []
    for m in df.columns:
        g = cat[m][1]
        if g not in groups:
            groups.append(g)
    status_map = summary.set_index("sample")["status"]
    rep.section("Per-sample metrics")
    sec_no = rep.section_no
    for gi, g in enumerate(groups):
        ms = [m for m in df.columns if cat[m][1] == g]
        tdf = pd.DataFrame({"sample": df.index, "status": status_map.loc[df.index].values})
        for m in ms:
            tdf[m] = [fmt_num(v, cat[m][2]) for v in df[m]]
        w = (1 - 0.22 - 0.07) / len(ms)
        cols = [("sample", "Sample", 0.22, 36, "left"), ("status", "Status", 0.07, None, "left")]
        cols += [(m, textwrap.fill(cat[m][0], max(12, int(w * 140))), w, None, "right") for m in ms]
        big = len(tdf) > int(settings["max_samples_bar_plot"])
        rep.table(f"{sec_no}.{gi + 1} Per-sample metrics: {g}", tdf, cols,
                  status_col="status", max_lines=42 if big else 28, font=6.5 if big else 7.5)

    figure_pages(rep, df, summary, cat, settings, host_run)
    if custom_depletion:
        custom_depletion_page(rep, custom_depletion)
    notes_page(rep, df, cat, settings, primary)
    versions_pages(rep, versions)
    rep.close()
    log(f"Wrote {out_pdf}")
    log("Status counts: " + ", ".join(f"{k}={v}" for k, v in summary['status'].value_counts().items()))


if "snakemake" in globals():
    smk = globals()["snakemake"]
    if smk.log:
        sys.stderr = open(str(smk.log[0]), "w")
    p = smk.params
    main(sources=dict(p.sources), settings=dict(p.settings or {}),
         outdir=os.path.dirname(str(smk.output.pdf)),
         outputs={k: str(v) for k, v in smk.output.items()},
         environmental=bool(p.environmental), skip_dir=p.skip_dir, versions=p.versions,
         start_from=str(getattr(p, "start_from", "raw") or "raw"),
         custom_depletion=dict(getattr(p, "custom_depletion", {}) or {}) or None)
elif __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sources", required=True, help="JSON: {source: {sample: path | [r1, r2]}}")
    ap.add_argument("--settings", help="JSON with qc_report_settings overrides")
    ap.add_argument("--outdir", required=True)
    ap.add_argument("--environmental", action="store_true")
    ap.add_argument("--start-from", default="raw",
                    choices=["raw", "trimmed", "host_removed", "assembly"])
    ap.add_argument("--custom-depletion", help="JSON: manifest path, abs_threshold, rel_threshold, keep_removed")
    ap.add_argument("--skip-dir", default="Reports/Skipped")
    ap.add_argument("--versions", default="Data/opustaxa_versions.txt")
    a = ap.parse_args()
    with open(a.sources) as fh:
        src = json.load(fh)
    st = {}
    if a.settings:
        with open(a.settings) as fh:
            st = json.load(fh)
    cd_opts = None
    if a.custom_depletion:
        with open(a.custom_depletion) as fh:
            cd_opts = json.load(fh)
    main(src, st, a.outdir, environmental=a.environmental, skip_dir=a.skip_dir, versions=a.versions,
         start_from=a.start_from, custom_depletion=cd_opts)
