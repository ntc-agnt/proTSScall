# proTSScall — optimized-build adoption runbook

Steps to satisfy ourselves that `proTSScall_optimized.R` is equivalent to the
original `proTSScall.R` **before** we replace the original with it and drop the
`_optimized` suffix.

## What "equivalent" means here

The optimized build is a drop-in replacement whose **data outputs are
byte-identical on any valid fresh run**, defined over the **five data outputs**:

- the make_heatmap matrix `*_25mer_+-2kb.txt`, and
- the four `formakeheatmap` files: `*_inactive_`, `*_non-dominant_`,
  `*_dominant_`, `*_+250.TES.min400_`.

`complete.txt` carries a `Sys.time()` stamp and is **intentionally not
reproducible** — exclude it from every comparison.

The optimized build also adds **fail-fast behavior that only fires on bad input
or interrupted re-runs** (arg/input validation, external-step exit-code checks,
`mkdir -p`/`ln -rsf` idempotency, matrix-column assert, chr-naming assert). These
are intentional divergences: they make the script stop loudly where the original
would produce empty/wrong output and exit 0. **They never change the output of a
valid fresh run** — Gate C confirms that.

Adoption requires **all of Gate A, B, C to pass**. Gate D is recommended coverage.

---

## Gate A — unit equivalence of the rewritten hot loop (sandbox, done)

The only algorithmic change is Lever A: the two per-row R loops (dominant-TSS
pick + co-located dedup) replaced by vectorized group ops. `equivalence_dominant_dedup.R`
carries faithful inline transcriptions of the **original** loops (`orig_dominant`,
`orig_dedup`) and compares them against the vectorized forms on randomized inputs
— so it stays valid even after the original file is replaced.

```bash
Rscript test/equivalence_dominant_dedup.R 20000
```

**Pass criteria:**
- `0` dominant mismatches, `0` dedup mismatches across all trials.
- A non-trivial count of trials exercised the dedup start-key tie-break
  (last run: 2,983 of 20,000).

**Status:** ✅ done — 20,000 trials, 0 mismatches, 2,983 tie-break cases.
Re-run after any further edit to the dominant/dedup code.

---

## Gate B — real-data end-to-end on O2 (required; cannot run in the sandbox)

This is the gate the unit harness does **not** cover: the full pipeline glue
(arg parse → merge → make_heatmap → matrix parse → TSS+150 activity sum →
inactive/active split → dominant pick → dedup → `+250/−250` gene-body shift →
file writes) on real reads. It needs the compiled NIH tools (`make_heatmap`,
`bedgraphs2stdBedGraph`) and a real pipeline2 outdir — both O2-only.

> **Note — Gate B also covers the toolchain swap.** The optimized build prefers
> `bedgraphs2stdBedGraph_optimized` **and** `make_heatmap_optimized` (falling back
> to the standard builds), while the original calls the standard builds. Both
> optimized builds are byte-identical to their standard counterparts (per their
> own NIH_scripts byte-diff tests), so Gate B's `IDENTICAL` result additionally
> confirms that swap on real data. To isolate *just* the R-logic change, point the
> optimized build's `nihBase` at the standard binaries (or remove the
> `*_optimized` binaries from `PATH`) so both runs use the same toolchain.

Run on **at least one** real dataset; **two or three** (different genome / depth /
sample count) is stronger.

```bash
module load gcc/6.2.0 R/4.0.1
PT=/path/to/protsscall                 # this repo, claude/vibrant-clarke-6uqmti branch
TSS=/path/to/hg38.basic_formakeheatmap.txt
SRC=/path/to/pipeline2_outdir          # real outdir containing bedGraphs/
```

```bash
# 1. chr21-only inputs, in two independent working copies
#    (the script mutates bedGraphs/ in place, so each build gets its own copy)
bash "$PT/test/downsample_chr21.sh" "$SRC" /scratch/chr21_orig chr21
cp -r /scratch/chr21_orig /scratch/chr21_opt
```

```bash
# 2. original build
cd /scratch/chr21_orig && Rscript "$PT/proTSScall.R" "$TSS" 4
```

```bash
# 3. optimized build
cd /scratch/chr21_opt && Rscript "$PT/proTSScall_optimized.R" "$TSS" 4
```

```bash
# 4. compare the matrix + 4 formakeheatmap files by suffix (outPrefix = dir name,
#    so it differs between the two runs; complete.txt is excluded deliberately)
for f in /scratch/chr21_orig/pro_tss/*; do
  b=$(basename "$f")
  case "$b" in complete.txt) continue;; esac
  s=$(echo "$b" | sed 's/^[^_]*_[^_]*_//')          # strip the two-field outPrefix
  o=$(ls /scratch/chr21_opt/pro_tss/*_"$s" 2>/dev/null)
  if [ -n "$o" ] && cmp -s "$f" "$o"; then echo "IDENTICAL  $s"; else echo "DIFFERS    $s"; fi
done
```

**Pass criteria:** every line `IDENTICAL` (expect 5: the matrix + 4
formakeheatmap files), on each dataset tested. Any `DIFFERS` blocks adoption —
investigate before proceeding.

> Scale note: chr21 keeps the run fast while exercising the full toolchain. For
> one of the datasets, consider a **whole-genome** run too (drop step 1, point
> both runs at full copies of `$SRC`) to confirm equivalence at production size
> and to measure the real speedup.

### Suggested sbatch resources (fully-optimized, whole-genome run)

Sizing for the production (whole-genome) run, grounded in the
`make_heatmap_optimized` benchmarks (NIH_scripts `make_heatmap/README_optimized.md`
+ `NUMERICS.md`): 12M hits × 20k TSS peaks at **~543 MB @ `-t 6`** (vs ~404 MB
serial), the workload is **memory-bandwidth-bound so thread scaling flattens past
~4–6** (only ~1.4–2× over `-t 1`, never N×), and `bedgraphs2stdBedGraph_optimized`
streams the merge at ~110× lower peak RAM. The remaining memory consumer is the R
process holding the ~N×160 matrix (a full human TSS/TES list is a few hundred MB
per copy).

```bash
#SBATCH -p short
#SBATCH -t 0-0:30      # merge (streaming) + make_heatmap (seconds) + vectorized R = a few min
#SBATCH -c 6           # make_heatmap_optimized flattens at ~4–6 threads; R logic is single-threaded
#SBATCH --mem=8G       # mh peaks <1 GB even threaded; headroom for the R matrix at whole-genome size

# threads arg (3rd positional) == -c, so make_heatmap runs -t 6:
Rscript "$PT/proTSScall_optimized.R"  "$TSS"  <read_threshold>  6
```

- **`-c 6` / threads 6** — honest floor is 4 (the benchmark box was 4-core and
  already captured most of the win); 6 matches the ecosystem's hard-coded `-t 6`
  and grabs the last ~1.4×. Above 6 is wasted allocation.
- **`--mem=8G`** — generous; lean target ~4 G once measured.
- **`-t 0-0:30`** — absorbs filesystem/cluster variance; the compute is minutes.
- **Byte-identity is not at risk from the `-t`:** `make_heatmap_optimized` is
  byte-identical at *every* thread count (file-ordered delta replay), float data
  included. The only divergence `NUMERICS.md` flags is signed/differential tracks
  (WT−KO, log2FC); proTSScall feeds non-negative 3′ read counts, so it is in the
  exact/`~1e-14` regime — no tolerance concern.
- **Tighten from `sacct`:** after the first real run,
  `sacct -j <id> --format=MaxRSS,Elapsed,AllocCPUS` → pull `--mem` and `-t` down
  to the measured envelope.

(chr21 Gate B/C runs are far smaller — `-c 2 --mem=4G -t 0-0:15` is plenty there.)

---

## Gate C — confirm the behavior changes are output-neutral on valid input

Gate B already proves this implicitly (identical outputs on a valid run). This
gate makes it explicit and checks the fail-fast paths actually fire, so we adopt
knowing the new guards are a strict safety improvement, not a silent behavior
shift.

On O2 (or any box with the tools), using the same `/scratch/chr21_opt` setup:

1. **Valid run is unchanged** — already shown by Gate B (5× IDENTICAL).
2. **Bad args stop early** (original would proceed):
   ```bash
   Rscript "$PT/proTSScall_optimized.R" /no/such/list.txt 4     # -> stops: list not found
   Rscript "$PT/proTSScall_optimized.R" "$TSS" notanumber       # -> stops: non-finite threshold
   ```
3. **chr-naming mismatch stops before make_heatmap** (original would call
   everything inactive and exit 0): run against a TSS list whose chroms lack the
   `chr` prefix (or a mismatched-prefix copy) and confirm it stops with the
   NTC-015 message instead of writing an all-inactive result.
4. **A failed external step stops the run**: confirmed by the `run()` wrapper
   (non-zero exit → `stop`); spot-check by pointing at a missing/renamed NIH
   binary once and seeing it abort with the failing command.

**Pass criteria:** valid run identical (Gate B); each bad-input case aborts with
a clear message rather than producing output.

---

## Gate D — edge-case coverage (recommended)

Pick datasets / slices that hit these, or confirm they occur in the Gate B runs:

- **Dedup tie-break on real data** — two dominant TSSs at the same start
  position (keep longer transcript; tie → lower ENSG). Gate A fuzzes this; a real
  occurrence is reassuring.
- **`min400` boundary** — genes with transcript length right at the 400 filter
  for the `+250.TES.min400` output.
- **Empty / tiny active set** — a very low-depth sample or a high `read_threshold`
  so few/no TSSs are active; confirm both builds write the same (possibly empty)
  files without erroring.
- **Single-gene / single-chrom** input (the chr21 slice already partly covers this).

**Pass criteria:** identical outputs across builds on each case.

---

## Adoption mechanics (only after Gates A–C pass)

Do these on the dev branch `claude/vibrant-clarke-6uqmti`; open the PR into
`main` as a separate explicit step.

1. **Archive the pre-adoption original** so the reference survives the rename
   (there are currently no tags in this repo). Tag a commit where `proTSScall.R`
   is still the original loop build — i.e. before the `git mv` below:
   ```bash
   git tag -a proTSScall-v1-loops -m "proTSScall.R original per-row-loop build, pre-optimized-adoption"
   git push origin proTSScall-v1-loops
   ```
   (The unit harness in Gate A also keeps the original logic inline, so the
   reference is doubly preserved.)

2. **Replace the original with the optimized build** (in-place, TSScall
   convention — the repo's primary entry becomes the optimized code):
   ```bash
   git rm proTSScall.R
   git mv proTSScall_optimized.R proTSScall.R
   ```

3. **Fix up the new `proTSScall.R`:**
   - Update the file header (lines 1–5): drop "parallel file / kept untouched /
     intended to eventually replace", restate it as the single current build and
     note the pre-adoption original lives at tag `proTSScall-v1-loops` + in the
     Gate A harness.
   - Grep for any remaining `_optimized` self-references in the file.

4. **Rewire references across the repo:**
   ```bash
   grep -rn "proTSScall_optimized" . --exclude-dir=.git
   ```
   Update `README.md`, `REVIEW.md`, `test/*.R` comments, and the ecosystem
   catalog note so nothing points at the old filename. (README's `Rscript
   proTSScall.R` invocation already matches — just confirm.)

5. **Changelog** — append to `.claude/ntc-changelog.md`: optimized build adopted
   as the default `proTSScall.R`; original archived at `proTSScall-v1-loops`;
   note which Gate B datasets passed (name + genome + 5× IDENTICAL). `affects
   results: no (byte-identical on valid input; new fail-fast on bad input)`.

6. **Final self-check before PR:**
   - `Rscript test/equivalence_dominant_dedup.R 20000` still passes against the
     renamed file's logic.
   - `grep -rn "proTSScall_optimized"` returns nothing but historical changelog
     lines.

## Rollback

If a Gate B `DIFFERS` surfaces after adoption, `git revert` the rename commit (or
check out `proTSScall-v1-loops:proTSScall.R`) to restore the original entry point
while the discrepancy is investigated. No data migration is involved — the
outputs are plain text files.
