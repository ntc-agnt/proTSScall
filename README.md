# proTSScall

Call the single **active, dominant transcription start site (TSS) per gene** from
PRO-seq data.

Given a per-base PRO-seq 3′ signal and an annotation of candidate TSS/TES
positions, proTSScall measures TSS-proximal transcription at every candidate,
drops the ones below a read threshold ("inactive"), picks one dominant TSS per
gene from the survivors, removes co-located duplicates, and writes the resulting
gene-list files in the shared `formakeheatmap` format for downstream metagene,
heatmap and pausing-index tools.

> **proTSScall is not a fork of TSScall.** TSScall *discovers* TSSs de novo from
> 5′ signal; proTSScall *selects* a dominant TSS per gene from an existing TSS/TES
> list using 3′ signal. Different inputs, different mechanism — the name
> similarity is historical.

---

## Where it sits in the pipeline

```
pipeline2 (PRO-seq)  ──►  1-nt 3′ bedGraphs  ─┐
                                              ├─►  proTSScall  ──►  pro_tss/*_formakeheatmap.txt
GGA / Genome_Onboarding ──► TSS/TES list    ─┘                         │
  (*_formakeheatmap.txt)                                               ├─►  metagene_heatmap_tool (-proTSS)
                                                                       └─►  pauseIndex
```

- **Upstream inputs:** 1-nt, 3′ strand-split bedGraphs from NTC PRO-seq mapping
  (`pipeline2`), and a TSS/TES candidate list in `formakeheatmap` format
  (from GeneAnnotationScripts / Genome_Onboarding).
- **Downstream consumers:** the `*_dominant_formakeheatmap.txt` and
  `*_+250.TES.min400_formakeheatmap.txt` outputs anchor `metagene_heatmap_tool`
  (its `-proTSS` arm) and `pauseIndex`.

---

## Quick start

Run from the **top level of an NTC PRO-seq output directory** (`outdir/`) — the
directory that contains a `bedGraphs/` subdirectory:

```bash
Rscript /path/to/proTSScall.R <tss.tes_list> <read_threshold> [threads]
```

| argument | meaning |
|---|---|
| `tss.tes_list` | **Full path** to the TSS/TES candidate list, a `*_formakeheatmap.txt` file (e.g. `hg38.basic_formakeheatmap.txt`). |
| `read_threshold` | TSS-proximal read cutoff. A TSS with **more than** this many reads in TSS→+150 is "active"; `<=` is "inactive". Typical value: `4`. |
| `threads` *(optional)* | `make_heatmap` thread count (default `6`). make_heatmap is the wall-time bottleneck and runs multi-threaded, so more threads = faster; output is **byte-identical at any value**. Give the Slurm job this many cores (`sbatch -c`). |

Example (HMS O2, Slurm):

```bash
#!/bin/bash
#SBATCH -p short
#SBATCH -t 0-1
#SBATCH --mem=32G
#SBATCH -c 6

module load gcc/6.2.0 R/4.0.1
# 3rd arg = make_heatmap threads; keep it equal to -c above
Rscript /path/to/proTSScall.R /path/to/hg38.basic_formakeheatmap.txt 4 6
```

Keep `-c` equal to the `threads` arg (both default 6): `make_heatmap` is the
wall-time bottleneck and now runs multi-threaded, so more cores = faster at any
`-t` (byte-identical) — raise both together (e.g. `12`/`12`) for a faster run.
`--mem` is sized by genome + list size; the optimized merge keeps peak memory
low, so ~32G is ample for human — check `MaxRSS` on the first run and trim.

---

## Inputs

### 1. PRO-seq 3′ bedGraphs (discovered, not passed as an argument)

In `bedGraphs/`, proTSScall globs the per-sample 1-nt **3′** tracks by name:

```
bedGraphs/
  <sample>_3pr_forward.bedGraph
  <sample>_3pr_reverse.bedGraph
  ...
```

All `*_3pr_forward.bedGraph` are merged into one forward track and all
`*_3pr_reverse.bedGraph` into one reverse track (summed over identical
intervals). Tracks **must** be named `*_3pr_{forward,reverse}.bedGraph` — this is
the standard `pipeline2` 3′ output. 0-based, chr-prefixed, minus strand stored
positive (standard NTC stranded-bedGraph convention).

### 2. TSS/TES candidate list (`formakeheatmap`)

A tab-delimited file. Column 1 is the row key; the logic reads specific later
columns **by position**, so the list must be in exact `formakeheatmap` order:

| column | var | meaning |
|---|---|---|
| 1 | *(row name)* | transcript ID (e.g. `ENST…`) |
| 2 | `V2` | description (carried through, unused) |
| 3 | `V3` | chromosome |
| 4 | `V4` | start coordinate |
| 5 | `V5` | end coordinate |
| 6 | `V6` | strand (`+` / `-`) |
| 7 | `V7` | **gene ID** (e.g. `ENSG…`) — the per-gene grouping key |
| 8–9 | `V8`,`V9` | carried through, unused |
| 10 | `V10` | transcript length |

The file needs **≥ 10 tab columns** (≥ 9 data columns after the row name).
Columns `V3`–`V7` and `V10` must be in these positions — a differently-ordered
list is silently miscomputed (the hardened build validates column count but not
semantics).

---

## What it does, step by step

1. **Merge** per-sample 3′ bedGraphs into one forward and one reverse track
   (`bedgraphs2stdBedGraph`), under `bedGraphs/forward/` and `bedGraphs/reverse/`.
2. **Build a make_heatmap matrix** over every candidate TSS, **TSS ± 2 kb in
   25-bp bins** (`make_heatmap -t <threads> -l s -s s --nohead … -2000 25 160`;
   threads = optional 3rd arg, default 6). Matrix
   columns are bins named `X<start>.<end>` (e.g. `X0.24`, `X25.49`, …).
3. **Score TSS-proximal activity** = row-sum over bins **`X0.24` through
   `X125.149`**, i.e. the six 25-bp bins spanning **TSS → +150**.
4. **Active / inactive split:** `reads > read_threshold` → active; `<=` →
   inactive (written out as-is).
5. **One dominant TSS per gene** from the active set (see tie-breaks below).
6. **Deduplicate** co-located dominant calls (see tie-breaks below).
7. **Derive dominant gene bodies:** from the dominant file, keep transcripts with
   `V10 ≥ 400` and shift the TSS inward by 250 bp (`+250.TES.min400`).

Outputs are first written to a `pro_tss_tmp/` staging directory and only moved
into `pro_tss/` once every step has succeeded, so a failed run never leaves
partial files in the final directory.

### Dominant-TSS selection (step 5)

Group active TSSs by gene ID (`V7`). The winner for each gene is:

1. **Most TSS-proximal reads** (largest TSS→+150 row-sum).
2. **Read tie → more upstream TSS (strand-aware):** on `+`, the smaller `V4`
   (start) wins; on `-`, the larger `V5` (end) wins.
3. **Full tie → the first TSS in matrix-row order** is kept.

Any strand symbol other than `+`/`-` aborts the run.

### Dedup of co-located dominants (step 6)

Dominant TSSs that share a **start key** — `chr.coord.strand`, where `coord` is
`V4` on `+` and `V5` on `-` — are collapsed to one:

1. **Longest transcript wins** (largest `V10`).
2. **Length tie → lower ENSG number:** the first run of digits in the gene ID
   (`V7`) is compared numerically and the smaller value kept. *(Assumes
   Ensembl-style IDs — human/Ensembl-specific.)*
3. **Full tie → the last call in dominant-list order** is kept.

---

## Outputs (in `pro_tss/`)

`<P>` is the outdir name; `<tssPrefix>` is the TSS-list basename minus
`_formakeheatmap.txt`.

| file | contents | typical use |
|---|---|---|
| `<P>_<tssPrefix>_inactive_formakeheatmap.txt` | TSSs at/below threshold | background / QC |
| `<P>_<tssPrefix>_non-dominant_formakeheatmap.txt` | active but non-dominant TSSs | secondary TSS analyses |
| `<P>_<tssPrefix>_dominant_formakeheatmap.txt` | **one dominant TSS per gene** | the primary product → MHT / pauseIndex |
| `<P>_<tssPrefix>_+250.TES.min400_formakeheatmap.txt` | dominant gene bodies (`V10 ≥ 400`, start shifted +250) | gene-body / metagene analyses |
| `<P>_<tssPrefix>_25mer_+-2kb.txt` | the make_heatmap matrix | intermediate / reuse |
| `complete.txt` | run-completion timestamp | marker (not reproducible) |

All five data files are plain tab-delimited `formakeheatmap` tables.

---

## Dependencies

- **R** (base packages only — no CRAN/Bioconductor dependencies). On O2:
  `module load gcc/6.2.0 R/4.0.1`.
- **NIH_scripts binaries**, resolved relative to the NTC scripts tree
  (`.../scripts/NascentTranscriptionCore/NIH_scripts/`):
  - `bedgraphs2stdBedGraph` — merges the per-sample 3′ tracks.
  - `make_heatmap` — builds the TSS ± 2 kb matrix.
- **HMS-O2 layout.** The scripts tree is selected from the invoked script's path
  (`/n/data1/cores/ntc/scripts` for `ntc`, `/n/data1/hms/bcmp/adelman/Scripts/ntc`
  for `adelman`). Off those paths it warns and defaults to the `ntc` tree.
  Externalizing these paths into a config file is tracked as **NTC-003**.
- **Standard input tree:** a PRO-seq `outdir/` with a `bedGraphs/` subdirectory of
  `*_3pr_{forward,reverse}.bedGraph` tracks.

---

## Implementation notes (performance, robustness, equivalence)

This build is a **vectorized, hardened** version of the original per-row-loop
script. Its data outputs are **byte-identical to the original on any valid run**;
the changes are performance and fail-fast safety.

**Performance.** The two hot loops — dominant-TSS-per-gene and co-located dedup —
indexed the annotation data frame by character row name once per active TSS,
giving `O(active × transcripts)` behavior. They are replaced by single grouped
`order`/`tapply` passes. Tie-breaks are reproduced exactly (dominant: first on a
full tie; dedup: last on a full tie), and the `write.table` subsetting is kept
verbatim so **row order — and therefore the bytes — is unchanged**.

**Robustness (fires only on bad input / interrupted re-runs; a valid fresh run is
unaffected).**
- Validates arguments and the TSS-list column count up front.
- Every external step (`bedgraphs2stdBedGraph`, `make_heatmap`, `awk`, `mv`) is
  exit-code checked, so a failed tool stops the run instead of silently producing
  empty/wrong output.
- Asserts the make_heatmap matrix actually has the TSS→+150 activity columns
  before scoring.
- **Chromosome-naming guard:** before `make_heatmap`, asserts the TSS-list and
  merged-bedGraph chromosome names share a convention; a `chr1` vs `1` mismatch
  would otherwise yield all-zero coverage and silently call every TSS inactive
  (exit 0).
- Resume-safe `mkdir -p` / `ln -rsf`.

**Optimized toolchain (byte-identical output).** Both NIH_scripts steps prefer
their optimized builds where deployed, falling back to the standard build:
- `bedgraphs2stdBedGraph_optimized` — streaming merge, ~110× lower peak memory,
  byte-identical on sorted pipeline input.
- `make_heatmap_optimized` — the multi-threaded build, byte-identical at every
  `-t`. make_heatmap is the wall-time bottleneck, so this is the main speedup; its
  thread count is the optional 3rd CLI arg (default 6).

### Validation

- **Unit equivalence** (`test/equivalence_dominant_dedup.R`): the vectorized
  dominant/dedup logic vs. faithful transcriptions of the original loops over
  **20,000 randomized trials — 0 mismatches**, 2,983 of them exercising the dedup
  tie-break. Run: `Rscript test/equivalence_dominant_dedup.R 20000`.
- **Equivalence scope:** byte-identity is defined over the **five data outputs**
  (the matrix + 4 `formakeheatmap` files). `complete.txt` carries a `Sys.time()`
  stamp and is intentionally not reproducible.
- **Real-data end-to-end** (`test/downsample_chr21.sh`, on-cluster): prepares a
  chr21 slice of a real PRO-seq outdir for a full-pipeline byte-for-byte
  comparison, which requires the compiled NIH binaries and real data (O2). See
  `test/ADOPTION_RUNBOOK.md` for the full gate sequence.

---

## Limitations & caveats

- **Rigid column positions.** The logic hard-codes `formakeheatmap` columns
  `V3`–`V7` and `V10`; a list not in that exact order is silently miscomputed.
- **Ensembl-specific tie-break.** The final dedup tie uses the lowest numeric part
  of the gene ID — assumes `ENSG`-style IDs.
- **O2-specific paths.** The NIH_scripts tree is selected from hard-coded
  `/n/data1/...` prefixes; portability is tracked as NTC-003.
- **No peak calling / no DE.** proTSScall only selects dominant TSSs; it emits
  gene lists, not tracks or statistics.

---

## License

MIT (see `LICENSE`).
