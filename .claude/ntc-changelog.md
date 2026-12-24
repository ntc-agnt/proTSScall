# proTSScall — revision changelog (for the NTC ecosystem manager)

<!-- THIS FILE IS OWNED BY THIS REPO. The ecosystem manager (ntc-ecosystem-context) READS it to
track pipeline revisions and keep its overseer context current; it does NOT overwrite it.
Append a new entry at the TOP whenever you make a notable change (a revision / version bump /
results-affecting fix), so the manager has visibility. Keep entries to one or two lines. -->

Entry format (newest first):
```
## <YYYY-MM-DD> · <version/tag or claude/branch> · <NTC-### if any>
- <one-line summary>; affects results: <yes|no>
```

<!-- entries below, newest first -->

## 2026-11-20 · claude/vibrant-clarke-6uqmti
- proTSScall.R (original): path-only fix, NIH_scripts AdelmanLab/ -> NascentTranscriptionCore/ for the relocated tools; logic untouched. affects results: no (same tools, new path)

## 2026-11-20 · claude/vibrant-clarke-6uqmti
- proTSScall_optimized.R: point NIH_scripts at the new location (./scripts/NascentTranscriptionCore/NIH_scripts, relocated from AdelmanLab/); base path defined once (nihBase) covering make_heatmap + bedgraphs2stdBedGraph. affects results: no (same tools, new path)

## 2026-11-20 · claude/vibrant-clarke-6uqmti
- proTSScall_optimized.R: merge step now prefers the optimized NIH_scripts build bedgraphs2stdBedGraph_optimized (streaming, ~110x lower peak memory, byte-identical output per its own harness) where deployed, falling back to the standard build; make_heatmap left standard. affects results: no (byte-identical merge)

## 2026-11-20 · claude/vibrant-clarke-6uqmti · NTC-001
- add proTSScall_optimized.R (parallel to the original, which is untouched): Lever A vectorized dominant-TSS + dedup (byte-identical, proven by test/equivalence_dominant_dedup.R — 20k randomized trials, 0 mismatches, 2983 exercising the dedup tie-break) replacing the O(active×transcripts) per-row loops; NTC-001 guards (arg/input validation, exit-code checks on every external step, mkdir -p / ln -rsf, matrix-column assert); NTC-015 chr-naming assert before make_heatmap. affects results: no (byte-identical on valid input; new fail-fast on bad input/mismatch)

## 2026-12-14 · claude/vibrant-clarke-6uqmti · NTC-001
- test/ADOPTION_RUNBOOK.md: added the equivalence-gate runbook for adopting proTSScall_optimized.R as the default proTSScall.R (drop _optimized). Gate A unit harness (done), Gate B O2 real-data chr21/whole-genome end-to-end (5 data outputs byte-identical, complete.txt excluded), Gate C fail-fast-is-output-neutral, Gate D edge cases; plus archive-tag/rename/rewire/rollback mechanics. affects results: no (doc)
- README.md: expanded from the terse usage note into a full reference (pipeline position, input bedGraph globbing + formakeheatmap column layout, step-by-step algorithm with exact dominant/dedup tie-breaks, make_heatmap bin math, output table, deps, O2 Slurm usage, and an implementation/validation section covering the vectorization + fail-fast guards + equivalence results) — to accompany the upstream adoption PR. affects results: no (doc)
- proTSScall_optimized.R: wire in make_heatmap_optimized (prefer-optimized / fall-back-to-standard via a shared resolveBin() helper, same pattern as the merge binary) and parameterize the make_heatmap thread count (optional 3rd CLI arg, default 6 = historical -t 6). make_heatmap is the wall-time bottleneck; make_heatmap_optimized is multi-threaded and byte-identical at every -t, so output is unchanged. README + test/ADOPTION_RUNBOOK.md updated (Gate B now also covers the toolchain swap). affects results: no (byte-identical)
- test/ADOPTION_RUNBOOK.md: added a "Suggested sbatch resources" subsection to Gate B — fully-optimized whole-genome sizing (-c 6 / --mem=8G / -t 0-0:30, threads arg == -c so make_heatmap runs -t 6), derived from the make_heatmap_optimized benchmarks (NIH_scripts README_optimized.md ~543 MB @ -t 6, memory-bandwidth-bound → scaling flattens at ~4-6 threads; bedgraphs2stdBedGraph_optimized streams at ~110x lower peak). Notes byte-identity holds at every -t for non-negative 3' counts, the sacct tighten-down step, and a smaller chr21 Gate B/C reservation. affects results: no (doc)
