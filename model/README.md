# `model/`: species head training (MobileNetV2)

This package builds the on-device image model: a MobileNetV2 1.0 backbone with a
**species head** that answers "is this sorghum?" before any cultivar matching
([ADR-0006](../docs/architecture/adr/0006-species-gate-before-cultivar.md)). Learned trait
heads come later and share the same backbone and file
([ADR-0004](../docs/architecture/adr/0004-learned-traits-behind-port.md)).

It produces:

| Output | Goes to | Used by |
|---|---|---|
| `traits-vN.tflite` (INT8, uint8 input, float logits) | app assets (Android and iOS) | `ImageModel` LiteRT runners |
| `traits-vN.json` (input spec, classes, temperature, threshold, eval numbers) | next to the `.tflite` | `shared/species` |
| Parity fixtures (`*.png` at model input size + `expected.json`) | `shared/src/commonTest/resources/species/` | Android and iOS parity tests (risk R7) |

Nothing here ships in the app, and the app never uses the network. Only this workstation
tool downloads photos.

## Status (2026-10-30)

- Done: class definitions, downloaders for iNaturalist, GBIF, Wikimedia Commons and Flickr,
  importers for the Mendeley Data and Figshare (GrainSet) datasets, folder importer, grouped
  splits, calibration maths, metadata format, training (resumable) and INT8 export code,
  unit tests. Manifests and the split are committed.
- Runs so far (test split, INT8, TF 2.17 converter unless noted). **v2-3 meets the ship bar**
  and is exported as `traits-v2`:

  | Run | Backbone | Sorghum-vs-not | Float / INT8 9-class |
  |---|---|---|---|
  | diag-1 | MobileNetV3-Small (TF 2.20) | 0.671 | 0.867 / 0.727 |
  | v2-1 | MobileNetV3-Small minimalistic | 0.765 | 0.780 / 0.693 |
  | v2-2 | MobileNetV2 1.0 | 0.857 (validation 0.936) | 0.842 / 0.810 |
  | **v2-3** | MobileNetV2 1.0, corrected split | **0.932** (validation 0.941) | 0.877 / 0.865 |

  v2-1 and v2-2 were scored with today's threshold rule. v2-2 was evaluated on a
  **defective split**: 1,499 Sorghum Disease photos chained into one near-duplicate group,
  all in test (see `SplitSettings`). v2-3 was trained and evaluated once on the corrected
  split, which was frozen before training. v2-3 test details: 6,088 photos (43% sorghum),
  sorghum precision 0.938 and recall 0.902, threshold 0.199, temperature 1.685, ECE 0.058
  before and 0.013 after temperature scaling, INT8 top-1 agreement with float 0.960.
- **Short classes:** finger millet and `no_plant` (see [Data reality](#data-reality)).
- Long jobs on this Mac: a process started from a non-interactive shell can be moved to the
  macOS background band and slow down 10x; `taskpolicy -B -p <pid>` lifts it.

## Decisions behind this code

- **Classes** (2026-10-21), in head output order (`sorghum_model/species_classes.py`):
  `sorghum_bicolor`, `johnson_grass`, `maize`, `sugarcane`, `pearl_millet`, `finger_millet`,
  `other_grass`, `other_plant`, `no_plant`. Johnson grass is a **named look-alike**, not
  sorghum: it is botanically *Sorghum* but not a crop cultivar. Each class has a group
  (`sorghum`, `lookAlike`, `otherPlant`, `noPlant`) that `shared/species` uses to decide.
- **Licences** (2026-10-23): CC0, CC BY, CC BY-SA, **CC BY-NC and CC BY-NC-SA**
  (`ALLOWED_LICENSES` in `manifest.py`), because the app is a non-commercial research tool
  (ARCHITECTURE.md section 2). **ASSUMPTION — confirm** before any commercial release: a
  commercial model would have to be retrained without the NC photos. No-derivatives (ND)
  licences, public-domain marks, GFDL-only files and unlicensed photos stay excluded. Every
  photo's attribution is kept in the manifest. The exported `traits-vN.json` lists the licence
  codes used under `trainingData.licenses` and sets `trainingData.nonCommercial` when any NC
  photo was used. Nothing else in the file changes, so the app's contract is unchanged.
- **Label quality differs by source**, and every manifest row has a `label_status`
  (`verified` or `unreviewed`). iNaturalist research grade (two thirds of identifiers agree),
  GBIF human-identified records and the public datasets (labelled by their authors) are
  `verified`. Wikimedia Commons categories and Flickr searches are `unreviewed`. **`split`,
  `train` and `export` drop unreviewed rows**; `review-labels` can verify them.
- **BioCLIP 2 review** (`review-labels`, `label_review.py`). **ASSUMPTION — confirm:** a
  zero-shot BioCLIP 2 (imageomics/bioclip-2) agreement counts as label verification. A plant
  row is verified when BioCLIP's top class is the row's class with probability >= 0.5; a
  `no_plant` row when the summed probability of all plant classes is < 0.2 (prompts "bare
  soil", "wooden board", "human hand", ...). Both thresholds are initial guesses in
  `LabelReviewSettings`. The verdict is appended to `label_source` ("bioclip-2 agreement
  p=0.91"); rows BioCLIP disagrees with stay unreviewed.
- **Migration rule (temporary):** manifests written before `label_status` existed are read
  with `commons` and `flickr` rows as unreviewed and every other source as verified
  (`LEGACY_UNREVIEWED_SOURCES`). Drop the rule once every committed manifest has the column.
- **GBIF portals:** Pl@ntNet's "automatically identified occurrences" dataset is **skipped**:
  GBIF lists it as human observation, but its names come from Pl@ntNet's classifier alone.
  Pl@ntNet "observations" and observation.org records are kept and named in `label_source`.
- **Duplicates across sources:** Commons files imported from iNaturalist or Flickr are
  skipped on download. At split time a 64-bit dHash finds near-duplicates across all sources
  except GrainSet and the Sorghum Disease dataset (Hamming distance <= 4, `SplitSettings`;
  their lab close-ups hash alike, so they are exempt): same-class copies put their groups together into one
  group, copies with different labels are both dropped (listed as `excluded` in the split
  manifest).
- **Ship bar** (`ExportSettings`): held-out sorghum-vs-not accuracy >= 0.90,
  |float - INT8| accuracy <= 0.02, a model that loads under XNNPACK, and conversion with
  TensorFlow 2.17 (the iPhone runs TensorFlowLiteSwift 2.17.0; a TF 2.20 conversion failed
  the iOS parity test on 2026-10-23). `export` refuses (exit 1, nothing written) below the
  bar, unless `--allow-below-bar`, which is for diagnostic exports only and sets
  `belowBar: true` in the metadata.
- **Backbone** (2026-10-29): MobileNetV2 1.0 (ImageNet weights), fine-tuned from
  `block_12_expand` on (`TrainingSettings`). The Keras MobileNetV3-Small weights lose about
  10 points to full-integer quantization before any fine-tuning: frozen backbone plus a
  linear head on 6,000 of our training photos scored, on 1,200 validation photos, float
  0.764 / INT8 0.662 for MobileNetV3-Small minimalistic and 0.793 / 0.792 for MobileNetV2
  1.0. Weight-only INT8 kept 97% top-1 agreement, so the loss is in the activations.
- **Sorghum threshold** (2026-10-29): the most accurate threshold on validation among those
  with at least 95% validation sorghum precision (`ExportSettings.min_sorghum_precision`).
  It replaced "the lowest threshold with 97% precision", which stopped too many real sorghum
  photos for the accuracy bar. **ASSUMPTION — confirm** the 95% floor.
- **Framework:** TensorFlow/Keras, for its built-in INT8 TFLite converter. Training runs on
  TensorFlow 2.20 (`train` extra) and export on 2.17 (`export` extra); Keras is 3.15.1 in
  both, so the checkpoint loads the same way.

## Photo sources

Each source has one module and one command, and writes its own manifest
(`manifests/species-<source>.csv`), so different sources can download in parallel. Every
command is resumable: files already on disk are not fetched again, a half-downloaded file
continues where it stopped, and manifest rows are saved every 200 photos and whenever a run
ends. All requests send a User-Agent naming the project, are paced at about one per second,
retry transient errors and honour a 429 `Retry-After` (`downloads.py`).

**Run one process per source, and so one per host.** Pacing is per process, so two runs
against one API would double the rate. A lock file next to the manifest
(`species-<source>.csv.lock`) refuses a second process on the same source; a lock left by a
killed process is taken over automatically.

| Source | Command | Classes | Group (for splitting) | Key |
|---|---|---|---|---|
| iNaturalist (research grade) | `inat-download` | all plant classes | observer | none |
| GBIF occurrences (human-identified, not fossil; iNaturalist's dataset excluded) | `gbif-download` | crops, look-alikes, other grasses | recorder, else institution, else dataset | none |
| Wikimedia Commons categories | `commons-download` | all classes, incl. `no_plant` | uploader | none |
| Flickr search | `flickr-download` | `no_plant` only | owner | `FLICKR_API_KEY` |
| SorghumWeedDataset (Mendeley `4gkcyxjyss`, CC BY 4.0) | `mendeley-import sorghum-weed` | sorghum, other grass, other plant | block of 20 consecutive file numbers | none |
| Sorghum Disease Image Dataset (Mendeley `fgb3cmfrg2`, CC BY 4.0) | `mendeley-import sorghum-disease` | sorghum | disease + block of 20 file numbers | none |
| GrainSet sorghum / maize (Figshare, CC BY 4.0) | `figshare-import grainset-sorghum` / `grainset-maize` | sorghum, maize (kernels) | capture session | none |

Notes:

- **GBIF:** a photo's licence is its own media licence when it has one, else the record's
  (observation.org publishes CC BY-NC records with CC BY-NC-ND photos). Images come from
  GBIF's image cache at 500 px wide. Most millet images are **herbarium sheets**; the label
  source names the basis of record, so training can drop them if they hurt field accuracy.
- **Mendeley and Figshare:** each dataset is pinned to the version whose layout was checked,
  and its licence is read from the API before anything is downloaded. Files are checked
  against the published sha256 (Mendeley) or md5 (Figshare). The datasets publish no plant
  ids, so their grouping is a heuristic (`PublicDatasetSettings`).
- **GrainSet** zips are 7.4 GB (sorghum) and 6.0 GB (maize); a fixed sample of 3,000 kernels
  per class is extracted (`PublicDatasetSettings.grain_images_per_class`).
- **Sources that need a key:** only Flickr. Create a free key at
  <https://www.flickr.com/services/apps/create/> and `export FLICKR_API_KEY=...`; without it
  the command stops with that instruction. Pl@ntNet and observation.org photos already
  arrive through GBIF, so they need no separate client.
- **GrainSet grouping** was checked on the real archives (2026-10-23): 102,750 sorghum
  kernels in 3,316 capture sessions (12-55 kernels each) and 19,000 maize kernels in 3,324
  sessions (1-15). Groups are capture sessions, never single kernels.

## Data reality

Upper bounds per class, counted on 2026-10-23 before per-photo licence checks, caps and
duplicates. iNaturalist: research-grade observations with an allowed photo licence. GBIF:
occurrences with images outside iNaturalist's dataset, split into human observations and
specimens (mostly herbarium sheets).

| Class | iNaturalist (no NC, 2026-10-21) | iNaturalist (with NC) | GBIF observations / specimens | Public datasets |
|---|---|---|---|---|
| Sorghum bicolor | 334 | 2,645 | ~665 / ~7,140 | 1,404 SorghumWeed, 7,167 disease, 3,000 grain |
| Johnson grass | 3,368 | 20,542 | ~800 / ~9,800 | |
| Maize | 217 | 2,468 | ~660 / ~3,470 | 3,000 grain |
| Sugarcane | 29 | 580 | ~80 / ~1,350 | |
| Pearl millet | 11 | 98 | ~8 / ~6,840 | |
| Finger millet | 4 | 46 | ~18 / ~1,360 | |
| Other grass (5 species) | 8,680 | 56,046 | ~4,000 / ~35,000 | 1,467 SorghumWeed grasses |
| Other plant (dicots) | millions | millions | not used | 1,441 SorghumWeed broadleaf weeds |
| No plant | none | none | none | Commons categories only (a few hundred) |

Downloads are capped per taxon (`--max-observations-per-taxon 3000`,
`--max-occurrences-per-taxon 2000`) and per record (3 and 2 photos). Training refuses to start
while any class has fewer than 50 train or 10 validation/test photos (`TrainingSettings`).
With NC photos, GBIF and the public datasets, every plant class should pass that bar, but
finger and pearl millet then rest mostly on herbarium sheets: their field-photo accuracy will
be weak until we add our own photos. **`no_plant` still needs our own photos** of the empty
board, soil and hands, the scenes the app actually sees.

## Cultivar data (2026-10-30)

Cultivar-labelled photos have their own manifest format (`cultivar_manifest.py`): the label
is an accession number, not a species class. Survey of sources, metric and plan:
[ADR-0011](../docs/architecture/adr/0011-cultivar-accuracy-target.md) (draft).

- `grin-download`: GRIN-Global's sorghum seed/panicle photos (USDA-ARS, public domain;
  9,410 images, 8,965 accessions, 11 plantings; all downloaded on 2026-10-30). Rows go to
  `manifests/cultivar-grin.csv`. GRIN's server answers slowly (about 6 s per image), so a
  full run takes most of a day; it is resumable.
- `grin-descriptors`: GRIN's race and trait observations for every photographed accession,
  mapped to IBPGR state codes (`grin_descriptors.py`), in
  `manifests/cultivar-grin-descriptors.csv`. Pages are cached, so a rerun fetches nothing.
- `cultivar-split`: writes `splits/cultivar-grin-v1.csv` and
  `splits/cultivar-grin-v1-summary.txt`. Per photo: `accession_split` (all photos of an
  accession together; for trait heads and the race model), `planting_split` (one planting
  per accession held out; for cross-planting matching), and `race` or `race_exclusion`.
  It drops exact repeated manifest rows, refuses two different rows with one source id,
  and fails if an accession or an image file is in two accession splits (checked on the
  written file). The summary reconciles the images GRIN lists, the images downloaded, the
  descriptor coverage, the race exclusions and the support per race and split.

```bash
uv run sorghum-model grin-download --data-root /Volumes/LaCie/sorghum-model/data/cultivar
uv run sorghum-model grin-descriptors
uv run sorghum-model cultivar-split
```

### Race labels and exclusions (`cultivar_races.py`)

An accession gets a scored race only when every GRIN race observation names the same one of
the fifteen Harlan & de Wet races (GRIN codes 01-15). Excluded accessions keep their photos
in the split (trait heads still use them) but are never trained on or scored by the race
model:

| `race_exclusion` | Values | Why |
|---|---|---|
| `no-race-observation` | (none) | GRIN has no race for the accession |
| `race-unknown` | Unknown (17) | GRIN itself does not know the race |
| `not-a-race` | Shattercane (16), Mixed, Breeding line | weedy form, mixed seed lot, pedigree status: not one race |
| `unmapped-value` | anything else | a value GRIN added later; map it before scoring |
| `conflicting-observations` | e.g. Durra + Durra-bicolor | plantings disagree; choosing one would be a guess |

Final counts (2026-10-30, after #36, `splits/cultivar-grin-v1-summary.txt`): 6,463 accessions
/ 6,721 images scored; excluded 2,204 no-race-observation, 6 race-unknown, 197 not-a-race (Mixed
182, Shattercane 13, Breeding line 2), 95 conflicting-observations, 0 unmapped-value.

Trait-mapping assumptions still to confirm (`grin_descriptors.py`): Straw glume -> IBPGR
White, Colourless midrib -> White, Lax panicle -> 1 "Very lax".

Which image a study-page row names (#36, 2026-10-30): a row's IMAGE cell shows the
accession's first image in GRIN, which can belong to another planting, and repeats it on the
"Second/Third/Fourth image" rows. The NOTE column links the row's own image on the old NPGS
server; `grin.parse_study_page` maps that link to the same file on the GRIN-Global server and
uses it. Before this, all 426 accessions photographed in two or more plantings had **the same
file** in each planting, so `planting_split` test photos were copies of training photos, and
the extra images of 13 accessions were never fetched. A rerun of `grin-download` re-fetches a
file only when the old manifest says it came from another URL, and reads the study pages from
the `grin-descriptors` page cache.

### Race label crosswalk (T24, #50, 2026-10-30)

How reliable are GRIN's race labels? `race-crosswalk` matches every sample of the Frontiers
2023 race genomics panel (Table 1, CC BY 4.0, figshare 22292089) to a GRIN accession and
compares the two races (`frontiers_races.py`, `grin_accessions.py`, `race_crosswalk.py`).

- **Identity:** a Frontiers name (PI, NSL or IS number) is `matched` when exactly one GRIN
  sorghum accession lists that number on its public detail page, `ambiguous` when several do,
  and `failed` otherwise. GRIN's search is fuzzy, so every sorghum hit is opened and checked
  (only the exact accession for a PI). Search and detail pages are cached in
  `<data>/cultivar/grin-accession-pages`. The detail page also gives the ICRISAT IS number.
- **Race:** GRIN's label is the race model's own (`race_labels` over every GRIN race study).
  Races are compared by basic-race parents, because Frontiers writes "Bicolor-caudatum" where
  GRIN writes "Caudatum-bicolor". Each row keeps both labels and the reason for any mismatch.
- **ICRISAT (Genesys):** not read. The Genesys API answered HTTP 401 (bearer token) and its
  download needs a login, so `genesys_race` is blank. Adding it needs a Genesys export.

```bash
uv run sorghum-model race-crosswalk   # downloads the workbook (md5-checked), then GRIN pages, paced 2 s
```

Output: `manifests/race-crosswalk-frontiers.csv` (281 rows) and `-summary.txt`. Results:

| Frontiers name | samples | matched | failed | GRIN-photographed |
|---|---|---|---|---|
| IS (ICRISAT) | 71 | 40 | 31 (GRIN does not hold them) | 5 |
| NSL | 41 | 28 | 13 | 0 |
| PI | 156 | 156 | 0 | 17 |
| sample name (Yan 2018, no genebank number) | 13 | 0 | 13 | 0 |
| **all** | 281 | 224 (none ambiguous) | 57 | 22 |

Of the 224 matched accessions, 58 have a scored GRIN race (164 have no GRIN race observation,
mostly the recent PI 66xxxx accessions; one is conflicting, one Unknown). Agreement on those 58
(Wilson 95% intervals):

| Frontiers race | n | same race | basic vs its intermediate | intermediates sharing a parent | different | exact agreement |
|---|---|---|---|---|---|---|
| Bicolor | 2 | 1 | 0 | 0 | 1 | 0.50 [0.09, 0.91] |
| Guinea | 9 | 7 | 1 | 0 | 1 | 0.78 [0.45, 0.94] |
| Caudatum | 17 | 13 | 3 | 0 | 1 | 0.76 [0.53, 0.90] |
| Kafir | 5 | 0 | 2 | 0 | 3 | 0.00 [0.00, 0.43] |
| Durra | 17 | 2 | 7 | 0 | 8 | 0.12 [0.03, 0.34] |
| Intermediate | 8 | 0 | 2 | 4 | 2 | 0.00 [0.00, 0.32] |
| **all** | 58 | 23 | 15 | 4 | 16 | **0.40 [0.28, 0.53]** |
| both name a basic race | 29 | 23 | | | 6 | **0.79 [0.62, 0.90]** |

What this means:

- **Two curators agree on the race of only 40% of shared accessions** (66% if a basic race and
  one of its intermediates count as agreeing). When both name a basic race, they agree on 79%.
  This is the label ceiling of any race score on single-source labels.
- Most disagreement is about intermediates. Frontiers' Durra accessions from Ethiopia (PI 276xxx)
  are Durra-bicolor (7) or Kafir-caudatum (4) in GRIN. These are one GRIN observation each.
- Kafir is the least reliable race: none of its 5 shared accessions agree exactly.
- Every mismatched GRIN label rests on **one** GRIN study. Labels confirmed by a second source are
  the only ones a sealed test can trust (`docs/architecture/type-evaluation-protocol.md`, 5.2).
- The sample is small and not random: Frontiers chose accessions for genomic race diversity. The
  intervals are wide. Treat the numbers as a warning about label noise, not as a precise rate.

### Core accessions to request (T26, #52, 2026-10-30)

`core-shortlist` proposes the seed to request for the type test (`type-eval-v1`,
`docs/architecture/type-evaluation-protocol.md`): per basic race, 150 core accessions (100
development and 50 test) plus 30 alternates (`core_shortlist.py`, `CoreShortlistSettings`).

- **Pool:** every accession on GRIN's race study pages whose race observations all name one basic
  race (12,629 of 22,314). Excluded with a reason: a second source names another race
  (Frontiers, `second-source-disagrees`), or no study page shows an orderable seed lot
  (`no-orderable-seed`, from the AVAILABILITY column on the day the pages were cached).
- **Ranking:** label confidence first (`corroborated` by Frontiers, then `repeated` in two or more
  GRIN plantings, then `single`), then how many catalogue traits GRIN has states for, then a fixed
  pseudo-random order. One country may fill at most 40% of a core while other countries have
  candidates.
- **Test-eligible** (protocol 5.2-5.3): a confirmed label (`corroborated` or `repeated`) and no
  GRIN photo in `accession_split` train or validation. The core swaps in eligible accessions
  where it can. A gap is reported, never filled with single-observation labels.
- **Seed request (placeholder):** 100 seeds per core and alternate accession, GRIN's usual
  packet. Replace it with the genebank's own quantity.

```bash
uv run sorghum-model core-shortlist   # reads cached GRIN pages and the T24 crosswalk; about 20 s
```

Output: `manifests/core-accession-shortlist.csv` (900 rows: race, rank, role, test-eligible,
accession, ICRISAT number, name, origin, label tier, GRIN race values, Frontiers race,
descriptor traits, GRIN split, seed quantity, GRIN URL) and `-summary.txt`:

| Race | GRIN pool | candidates | core / alternates | confirmed labels in pool | test-eligible in core (need 50) | shortfall |
|---|---|---|---|---|---|---|
| Bicolor | 855 | 848 | 150 / 30 | 7 | 4 | **test short by 46** |
| Guinea | 3,014 | 3,008 | 150 / 30 | 161 | 72 | none |
| Caudatum | 4,285 | 4,274 | 150 / 30 | 47 | 19 | **test short by 31** |
| Kafir | 673 | 667 | 150 / 30 | 0 | 0 | **test short by 50** |
| Durra | 3,802 | 3,789 | 150 / 30 | 86 | 50 | none |

Seed is not the limit: under 1.5% of the pool has no orderable lot. Confirmed labels are the limit.
Kafir has no accession with two agreeing race observations, and Bicolor has seven. The core of
every race is full for development. Three things can close the test gap, and none is done yet:

1. a sorghum race specialist names the race of the grown plants without seeing the GRIN label
   (`expert-verified`, protocol 5.2). This is the only route that works for Kafir today;
2. ICRISAT passport races from Genesys as a second source, which needs a Genesys login;
3. requesting extra Bicolor, Caudatum and Kafir alternates, so that the specialist's checks still
   leave 50 per race.

Until the gap is closed, protocol 5.1 holds every race's test count at the smallest race's.

### Basic-race training labels (T32, #62, 2026-10-30)

`race-label-clean` applies the confirmed-label rule (ADR-0013, protocol 5.2) to the basic-race
training and validation accessions of `accession_split` (`race_label_cleaning.py`,
`RaceLabelCleaningSettings`). Test accessions are not read: the GRIN test split was scored once
for basic-race-v1 and is seen.

- **Confirmed:** Frontiers 2023 names the same basic race (`corroborated`), or two or more GRIN
  plantings recorded the same race (`repeated`).
- **Excluded, one reason per accession:** `second-source-disagrees` (Frontiers names another race
  or an intermediate of it), `single-observation` (one GRIN observation, no second source),
  `conflicting-observations`, `intermediate-race`, `no-scored-race`.

```bash
uv run sorghum-model race-label-clean   # reads the split, descriptor and crosswalk manifests; about 1 s
```

Output: `manifests/basic-race-training-labels.csv` (7,618 accessions: tier, reason, weight) and
`-summary.txt`. Accessions (photos) labelled one basic race by GRIN:

| Race | train labelled | train confirmed | train single-obs. | train Frontiers disagrees | validation labelled | validation confirmed |
|---|---|---|---|---|---|---|
| Bicolor | 112 (114) | **3** | 109 | 0 | 21 | **0** |
| Caudatum | 1,568 (1,595) | 21 (8 corroborated, 13 repeated) | 1,545 | 2 | 342 (350) | 7 |
| Durra | 863 (940) | 27 (all repeated) | 836 | 0 | 197 (224) | 8 |
| Guinea | 153 (153) | **1** | 152 | 0 | 25 | **0** |
| Kafir | 126 (128) | **0** | 126 | 0 | 25 | **0** |
| **all** | 2,822 (2,930) | 52 | 2,768 | 2 | 610 (645) | 15 |

Only 1.8% of the training labels and 2.5% of the validation labels are confirmed. Confirmed-only
training is impossible: Bicolor, Guinea and Kafir fall below
`min_confirmed_train_accessions_per_race` (20), and Kafir has none at all.

**Fallback (chosen: weighting, option a).** The short races are not refilled. When any race is
short, every race is weighted the same way: confirmed 1.0, single-observation
`single_observation_weight` = 0.79 (the crosswalk's basic-race agreement, 23/29 [0.62, 0.90]:
the estimated share of one-curator labels that are right), and contradicted, conflicting and
intermediate labels 0. The other option, keeping single-observation labels only for the short
races, was rejected: Caudatum and Durra would train on 21 and 27 accessions next to 395
single-observation Bicolor, Guinea and Kafir photos. The two commonest races would look the
rarest, because the class balance would follow how often each race happened to be confirmed. Under the fallback, 2,820 training accessions (2,928 photos)
keep a weight above 0; only the 2 Frontiers-contradicted Caudatum accessions leave basic-race-v1's
training set. So the cleaned set is almost the all-label baseline with confirmed labels counting
a little more. Cleaning cannot change much until a second source covers the GRIN photos:
ICRISAT passport races (Genesys login) or a specialist's blind check.

### Race model plan (T4, #24)

Trained and scored once on test as race-v1 (T9, #32); results below. The plan as followed:

1. **Data.** Photos with a `race` in `splits/cultivar-grin-v1.csv`, split by
   `accession_split` (never by image; no accession or file crosses splits). Excluded labels
   are neither trained on nor scored.
2. **Model.** A race head (softmax over the scored races present in train) on the shared
   MobileNetV2 backbone, same input spec and preprocessing as the species head. Class
   weights balance races (support is very uneven). Augmentation must not hide traits that
   define race (no hue shift; mild crops only, panicle and spikelet shape must stay).
3. **Planting shortcut check.** Plantings differ in board, light and year, and race mix
   differs per planting. Report accuracy per planting and a planting-only baseline (predict
   the most common race of the photo's planting); the model must beat it clearly.
4. **Calibration.** Temperature fitted on validation after INT8 quantization
   (`calibration.py`), ECE reported. The group rule needs honest probabilities.
5. **Answer rule.** `race_evaluation.returned_group`: the fewest top races reaching
   `RaceEvaluationSettings.group_probability_mass`; a group above `max_group_size` is
   "unrecognized". Both are tuned on validation only.
6. **Metrics** (`race_evaluation.evaluate_races`, on test once): group-aware race accuracy
   (true race in group, over all photos, so abstaining never helps), coverage, selective
   accuracy, mean group size, per-race photo and accession support with in-group recall,
   and the confusion matrix (top-1 race, plus an "unrecognized" column). The 89% target is
   claimed only for group-aware accuracy at the reported coverage (ADR-0011); otherwise the
   measured result and its limits are published.

### Race model results (race-v1, T9 #32, 2026-10-30)

**The 89% gate was missed.** On the untouched test split (1,029 photos, 15 races) the INT8 model
answers 79.7% of photos with selective group-aware accuracy **0.768** (gate: 0.89 at >= 80%
coverage). Every threshold was chosen on validation only; test was scored once.

```sh
# train extra (TF 2.20), about 21 min on the 16 GB Mac (CPU): 50 s per frozen epoch, 75 s per fine-tune epoch
python -m sorghum_model.cli race-train --data-root <data>/cultivar \
  --starting-model <runs>/v2-3/run/species.keras --run-dir <runs>/race-v1/run
# export extra (TF 2.17): INT8, temperatures and answer rules on validation, one test scoring
python -m sorghum_model.cli race-export --data-root <data>/cultivar \
  --run-dir <runs>/race-v1/run --version 1 --out-dir <runs>/race-v1/export
```

- **Model:** traits-v2 MobileNetV2 1.0 backbone (run v2-3) with a new 15-race head, same uint8
  224 px centre-crop input. 10 head epochs on the frozen backbone, then 10 fine-tune epochs from
  `block_12_expand` with BatchNorm frozen (`RaceTrainingSettings`). Unweighted loss, best
  validation loss at the last epoch (1.537). Exported with the TF 2.17 converter.
- **Answer rules** (`race_evaluation.choose_answer_rule`, on INT8 validation outputs, target
  coverage + 0.02): 80% point mass 0.62, max group 3; 90% point mass 0.54, max group 3.

| Test (1,029 photos) | coverage | selective acc. | acc. over all photos | mean group | top-1 |
|---|---|---|---|---|---|
| INT8, 80% rule | 0.797 | **0.768** | 0.612 | 1.78 | 0.558 |
| float, same rule | 0.789 | 0.777 | 0.613 | 1.80 | 0.535 |
| INT8, 90% rule | 0.912 | 0.715 | 0.652 | 1.70 | |
| majority baseline (Caudatum) | 1.000 | 0.359 | 0.359 | 1.00 | 0.359 |
| planting baseline | 1.000 | 0.493 | 0.493 | 1.00 | 0.493 |

Gate: selective accuracy 0.768 < 0.89 and coverage 0.797 < 0.80 (validation coverage 0.829).
Passed: +0.275 over the better baseline (bar 0.10) and float/INT8 delta 0.009 (bar 0.02).
Temperature 1.33 (INT8); test ECE 0.093 before, 0.050 after. Per-race recall, support and the
confusion matrix are in `race-v1-report.txt` next to the model; in short, Caudatum (0.84) and
Durra (0.81) are found, and most intermediates are not (Kafir-caudatum 0.18, Caudatum-bicolor
0.09, Kafir-bicolor 0 of 7): they are answered as their dominant parent (Kafir-durra as Durra
31 of 57, Kafir-caudatum as Caudatum 30 of 57).

- **Secondary, not the gate:** read at the five basic races (a hit when a parent of the true
  race is among the parents of the returned group, `evaluate_basic_races`), the same answers
  score 0.978 at 0.797 coverage. Lenient by construction.
- **Planting shortcut:** inside every planting with more than 12 test photos the model beats
  that planting's commonest training race by +0.15 (Sudan 1993) to +0.73 (SP42 2006), so it
  is not only recognising the board. But a leave-one-planting-out check on train+validation
  (frozen features, linear head) shows race signal transfers to an unseen planting only
  partly: held-out top-1 0.58 (Sudan) to 0.16 (Isabela 2010).
- **What was tried on validation** (selective accuracy near 82% coverage): frozen-feature
  linear head 0.735 balanced, 0.773 unweighted; ImageNet backbone 0.749; MLP heads no better;
  fine-tuning at 1e-4 with balanced weights overfitted from its first epoch (0.658); letterbox
  instead of centre crop 0.771; 448 px input 0.777-0.795. None comes within 9 points of 0.89.
- **Why, and what would close the gap:** the intermediates are defined by spikelet and glume
  detail that a whole-board 224 px photo barely resolves, have 7-74 test photos each, and are
  scored against single GRIN labels whose own agreement is unknown. Closer data would be grain
  and spikelet close-ups per accession (the app's own grain photo), several plantings per
  accession, and many more photos of the ten intermediates; a measured inter-rater agreement on
  GRIN race labels would show the ceiling.

### Basic-race output (basic-race-v1, T14 #37, 2026-10-30)

A separately named output over the five basic races (Bicolor, Caudatum, Durra, Guinea, Kafir).
It is **not** the 15-race result and never replaces it.

- **Label rule** (`race_photos.split_basic_and_intermediate`): trained and scored only on
  accessions GRIN names as one basic race (4,223 photos: 2,930 / 645 / 648). The ten
  intermediates are **excluded**, not given a split parent target: an intermediate is not both
  parents at once, and a half-and-half target would teach the head that two basic races look
  alike. How the output answers intermediates is reported apart (below).
- **Model and rule:** same pipeline as race-v1 (`race-train --basic-races-only`,
  `race-export --basic-races-only`): traits-v2 backbone, 10 head + 10 fine-tune epochs, INT8,
  temperature (1.385) and answer rule chosen on INT8 validation. Groups hold at most two basic
  races (`BASIC_RACE_RULE_SEARCH`, set before scoring: three of five names most of the
  taxonomy). Test scored once.

| Test, 648 photos | rule (mass, max group) | coverage | selective acc. | acc. over all photos | mean group |
|---|---|---|---|---|---|
| INT8, 80% rule | 0.89, 2 | 0.793 | **0.965** | 0.765 | 1.29 |
| float, same rule | | 0.809 | 0.958 | 0.775 | 1.32 |
| INT8, 90% rule | 0.81, 2 | 0.904 | 0.945 | 0.855 | 1.26 |
| majority baseline (Caudatum) | | 1.000 | 0.573 | 0.573 | 1.00 |
| planting baseline | | 1.000 | 0.784 | 0.784 | 1.00 |
| race-v1 on the same photos, read at basic level (lenient: a parent in the group) | 0.62, 3 | 0.852 | 0.986 | | |
| race-v1, strict (the group's parents are exactly the true basic race) | | 0.852 | 0.531 | | |

Top-1: 0.861 INT8 (race-v1's top race has the true basic race as a parent on 0.883 of these
photos). ECE 0.045 before and 0.030 after temperature. The race gate (0.89 selective at >= 0.80
coverage with the 80% rule) is **missed on coverage alone**: 0.793 on test against 0.833 on
validation. The 90% rule, chosen on validation at the same time, reaches 0.945 at 0.904 on
test; it is reported, not substituted for the gate rule after the fact. Per-race in-group
recall at the 80% rule: Caudatum 0.83, Durra 0.82, Guinea 0.46, Bicolor 0.44, Kafir 0.18 (22
photos; mostly "unrecognized"). Report: `basic-race-v1-report.txt`.

Intermediates (384 test photos, never trained on), same rule: answered 0.654, and among the
answered a parent of the true intermediate is in the group 0.940 (Guinea-kafir 0.25, the rest
0.86-1.0). race-v1 predates the #36 image fix; its numbers above are its fixed model re-run on
the current files, with nothing re-chosen.

### Basic-race locked evaluation and error analysis (T18 #44, 2026-10-30)

**Locked record.** The test numbers below are basic-race-v1's single scoring, copied unchanged
from `basic-race-v1.json` and `basic-race-v1-report.txt`. Nothing here was re-scored on test.

- **Split manifest:** `model/splits/cultivar-grin-v1.csv`, column `accession_split`, sha256
  `62b79ec59dac20c74a934d2b7e26b4dc04fcf01a520c1357a8badba92970aa52`; photo manifest
  `model/manifests/cultivar-grin.csv`, sha256 `1c474aadd9797a65f96377280a4d476ef25a76bcf27b701dc897cd7f22c630f8`.
  Both checksums match the `provenance` block of `basic-race-v1.json`. Basic-race accessions only:
  2,930 train / 645 validation / 648 test photos.
- **Model file:** `basic-race-v1.tflite`, 2,713,712 bytes, sha256 `760da7ffed9c714697faca29c37fbb00c632b5a02eb0eea9fa55129866f327b8`,
  converted with TF 2.17.1. INT8 temperature 1.385, fitted on INT8 validation outputs.
- **Rules:** both were chosen at the same time on INT8 validation, before test was scored
  (`choose_answer_rule`, coverage margin 0.02, groups of at most two races):

| Rule | Chosen for | mass, max group | validation coverage / selective | **test** coverage / selective / over all photos |
|---|---|---|---|---|
| gate rule | 0.80 coverage | 0.89, 2 | 0.833 / 0.965 | **0.793 / 0.965 / 0.765** (gate missed: coverage < 0.80) |
| second rule | 0.90 coverage | 0.81, 2 | 0.935 / 0.944 | **0.904 / 0.945 / 0.855** (reported only) |

Test top-1 is 0.861 (INT8) and ECE is 0.030 after temperature. The gate is judged on the gate
rule alone. The second rule passing 0.89 at >= 0.80 coverage does **not** count as a pass,
because it would be a choice made after seeing the test result. basic-race-v1 is an
experimental output. It does not meet the 89% goal (ADR-0011), which is defined over the
fifteen races.

**Per-race outcome on test, gate rule** (counts from the report's confusion matrix and
in-group recall. "Wrong" means answered without the true race in the group):

| True race | photos (train photos) | in group (hit) | unrecognized | wrong | top-1 race of the answered photos |
|---|---|---|---|---|---|
| Caudatum | 371 (1,595) | 306 | 59 | 6 | Caudatum 302, Durra 8, Bicolor 2 |
| Durra | 191 (940) | 157 | 31 | 3 | Durra 151, Caudatum 9 |
| Guinea | 39 (153) | 18 | 19 | 2 | Guinea 13, Caudatum 7 |
| Bicolor | 25 (114) | 11 | 10 | 4 | Bicolor 7, Durra 4, Caudatum 3, Guinea 1 |
| Kafir | 22 (128) | 4 | 15 | 3 | Durra 3, Caudatum 2, Kafir 2 |
| **all** | 648 | 496 | 134 | 18 | |

Confusion counts (rows: true race; columns: top-1 race of an answered photo, then
unrecognized):

| | Bicolor | Caudatum | Durra | Guinea | Kafir | unrecognized |
|---|---|---|---|---|---|---|
| Bicolor | 7 | 3 | 4 | 1 | 0 | 10 |
| Caudatum | 2 | 302 | 8 | 0 | 0 | 59 |
| Durra | 0 | 9 | 151 | 0 | 0 | 31 |
| Guinea | 0 | 7 | 0 | 13 | 0 | 19 |
| Kafir | 0 | 2 | 3 | 0 | 2 | 15 |

What the errors show:

- **Low Guinea, Bicolor and Kafir recall is mostly abstention, not wrong answers.** Of their 53
  misses, 44 are "unrecognized" and 9 are wrong. These three races are 13% of test photos but
  33% of the abstentions (44 of 134) and half the wrong answers (9 of 18). When they are
  answered, selective accuracy is Guinea 18/20, Bicolor 11/15 and Kafir 4/7, against 306/312
  for Caudatum and 157/160 for Durra.
- **Errors flow toward the two large races.** Every off-diagonal Guinea answer is Caudatum (7).
  Bicolor goes to Durra (4) and Caudatum (3), and Kafir to Durra (3) and Caudatum (2). The minor
  races are almost never confused with each other (one Bicolor answered as Guinea). This fits
  the training support: Caudatum and Durra have 6-14x the training photos of the three minor races, and
  the loss was unweighted (`balanced_class_weights: false`).
- **The pattern was already on validation.** At the gate rule, validation Kafir in-group recall
  was 0 of 25 (19 unrecognized), Bicolor 6 of 21 and Guinea 13 of 25. So the test result was
  not a surprise from a lucky or unlucky split.
- **A looser rule moves minor-race abstentions into wrong answers.** At the second rule
  (0.81), Kafir is answered on 15 of 22 test photos, but only 5 are right (wrong top-1:
  Caudatum 7, Durra 5). Bicolor errors grow from 4 to 6 and Guinea from 2 to 5. A rule change
  cannot fix minor-race recall. It needs more minor-race photos or class weighting (a new model
  version and a fresh test).
- **Why the gate rule lost coverage on test (0.833 to 0.793).** The race mix explains only about
  0.005: test has more minor-race photos (86 of 648, against 71 of 645). Re-weighting the
  validation per-race coverage by the test mix gives 0.828. Most of the drop is in the large
  races: Caudatum coverage fell from 0.897 on validation to 0.841 on test, and Durra from
  0.862 to 0.838. The 0.02 margin was too small for a 645-photo validation split. The binomial
  SD of a coverage near 0.83 is about 0.015 on each split, so about 0.021 for the difference
  between them.

**Proposed revised rule. Chosen on validation only, NOT YET TESTED.** Keep the gate rule
search, but raise the coverage margin from 0.02 to 0.05. That is about 2.4 SD of the
validation-to-test difference, and it covers both drops seen so far (basic-race-v1 0.040,
race-v1 0.032). On the same INT8 validation outputs this chooses **mass 0.87, max group 2**:
validation coverage 0.859, selective accuracy 0.960, accuracy over all photos 0.825
(Kafir 1/25, Bicolor 7/21, Guinea 14/25). This rule was never scored on test. The existing test
split has already been seen, so a claim with this rule needs a fresh held-out set (for example
the phone ship test, ADR-0011). `RaceRuleSearchSettings.coverage_margin` keeps its default
(0.02) until that decision is made. Reproduce: the validation outputs come from
`basic-race-v1.tflite` on the 645 validation photos with temperature 1.385, and
`choose_answer_rule(..., replace(BASIC_RACE_RULE_SEARCH, coverage_margin=0.05))` gives the rule.
The 0.02 margin gives back the locked 0.89 rule with 0.8326 coverage, which checks the outputs.

### traits-v3: species and basic-race in one file (T19 #45, 2026-10-30)

`traits-v3.tflite` holds the species model (traits-v2) and the experimental basic-race output
(basic-race-v1) as two outputs of one LiteRT model, with one shared uint8 input
([ADR-0012](../docs/architecture/adr/0012-traits-v3-two-networks-one-file.md)). Nothing was
retrained or re-quantized. The two converted files are merged structurally
(`model_bundle.merge_models`), so each output is bit-identical to its source model, and both
locked evaluations still describe the file.

```sh
# export extra (TF 2.17): merge, check bit-identity, write metadata and both fixture sets
python -m sorghum_model.cli bundle-heads --version 3 \
  --species-export-dir <runs>/v2-3/export --species-fixtures-dir <runs>/v2-3/fixtures \
  --basic-race-export-dir <runs>/basic-race-1/export --data-root <data>/cultivar \
  --out-dir <runs>/traits-v3/export --fixtures-root ../shared/src/commonTest/resources
```

| | traits-v2 | traits-v3 |
|---|---|---|
| outputs (`headOrder`) | 0 species [9] | 0 species [9], 1 basicRace [5] |
| file size | 2,719,192 bytes | 5,433,744 bytes |
| sha256 | `127239c4443b9bfbb47875ba703c698a1bce6da80609f5e387d6845cf8c24d51` | `883d4f9962f68a45da202d5726feba2fd7e38343cce05f72eb3b41f5141c400c` |
| one inference, Mac CPU, XNNPACK, 1 / 4 threads | 2.8 / 1.3 ms | 5.8 / 2.6 ms |

- **Bit-identity:** `bundle-heads` refuses to write unless both merged outputs equal their
  source models exactly. It checks all 645 validation and 648 test basic-race photos and the
  12 species fixtures. The species fixtures' logits are unchanged; only `modelVersion` became 3.
- **`heads.basicRace`** in `traits-v3.json`:
  - `races` in output order
  - the INT8 temperature (1.385)
  - the gate answer rule chosen on validation (`groupProbabilityMass` 0.89, `maxGroupSize` 2)
  - `experimental: true` and `meetsAccuracyGoal: false`
  - a `status` text that says the output misses the 89% goal
  - the locked basic-race-v1 evaluation, unchanged
  - the source model's checksum and provenance

  `trainingData.sourceModels` records both source files.
- **Parity fixtures:** `shared/src/commonTest/resources/basic-race/` holds 10 basic-race test
  photos, two per race. Their answers include single races, pairs and "unrecognized". Each
  fixture has its INT8 logits, probabilities and the Python answer (`race_evaluation.returned_group`).
  The iOS test checks the logits within 2 x `logitStep` (0.0805) and checks that shared
  `readBasicRace` gives the Python answer.
- **Not a pass:** the basic-race output stays experimental. It does not meet the 89% race goal
  (#44), gates nothing, and no UI shows it.

## Trait heads (T12, #35, 2026-10-30)

Learned trait heads trained from GRIN descriptors on the GRIN photos, scored once on the
untouched `accession_split` test split. **No head passes the R6 gate**, so none is ready to
ship; the model is a research artifact (not bundled, `traits-vN` contract unchanged).

### Labels (`cultivar_traits.py`, `sorghum-model trait-labels`)

An accession gets a state for a trait only when every GRIN observation of it maps to the same
IBPGR state (`grin_descriptors.py` mappings). Otherwise it has no label for that trait (its
photos still serve the other traits), with the reason recorded:

| Exclusion | Meaning | Glume | Grain | Panicle |
|---|---|---|---|---|
| `no-observation` | GRIN has no value | 3,868 | 2,537 | 3,576 |
| `no-single-state` | only values without one IBPGR state (Tan, Mixed, Segregating; loose or semi-loose panicles, whose IBPGR state needs the branch habit GRIN does not record) | 973 | 938 | 2,188 |
| `conflicting-observations` | plantings name different states, or a state and a value without one | 51 | 79 | 37 |
| `unmapped-value` | a value missing from GRIN's code table | 0 | 0 | 0 |

Panicle uses each study's combined compactness + shape row; a study with only one of the two
counts as a value without a state. A head outputs the catalogue states with at least 20
training accessions (`TraitLabelSettings`); rarer states (grain 6 "Other", panicle 12 "Broom
corn") get no output and `shared/` would give them the floor. Coverage and per-state support
per split: `splits/cultivar-grin-v1-trait-summary.txt`. Not candidates: grain lustre (GRIN has
no lustre descriptor), midrib colour and plant pigmentation (leaf traits the panicle-and-grain
photos do not show). 100-seed weight is labelled for the probe only (a measured trait in the
catalogue).

Limits: the loose and semi-loose elliptical panicles (1,163 accessions) are absent from
training and scoring, so the panicle head has never seen them; GRIN boards have no colour card,
so colour is uncalibrated camera colour.

### Frozen-feature probe (validation only)

Linear heads on the cached traits-v2 backbone embedding (1280-d, flip-augmented), L2 chosen
by validation loss, ECE after a 2-fold temperature on validation accessions:

| Trait | Val photos | Accuracy | Macro recall | ECE | Majority | Planting |
|---|---|---|---|---|---|---|
| glumeColour | 652 | 0.584 | 0.290 | 0.028 | 0.485 | 0.560 |
| grainColour | 857 | 0.671 | 0.463 | 0.034 | 0.462 | 0.457 |
| panicleCompactnessAndShape | 515 | 0.676 | 0.565 | 0.038 | 0.456 | 0.546 |
| hundredSeedWeight (probe only) | 1,443 | 0.622 | 0.518 | 0.033 | 0.488 | 0.564 |

Hand-built colour features (linear-sRGB statistics of the sample pixels found by a Python port
of `shared/segmentation` ContrastMask, raw and divided by the board colour) did not help
glume colour (0.584) and helped grain colour a little (0.690 with the embedding; 0.645 alone).
Grain colour from colour statistics alone is close to the CNN, so it may belong as a
*measured* reader on colour-card-corrected grain photos (a T17 candidate).

### Model and test result (trait-heads-v1)

```sh
# train extra (TF 2.20): 15 frozen-head epochs, then fine-tuning from block_12_expand at 3e-5
python -m sorghum_model.cli trait-train --data-root <data>/cultivar \
  --starting-model <runs>/v2-3/run/species.keras --run-dir <runs>/trait-heads-1/run --fine-tune-epochs 20
# export extra (TF 2.17): INT8, one temperature per head on INT8 validation, one test scoring
python -m sorghum_model.cli trait-export --data-root <data>/cultivar \
  --run-dir <runs>/trait-heads-1/run --version 1 --out-dir <runs>/trait-heads-1/export
python -m sorghum_model.cli trait-ranking --outputs <runs>/trait-heads-1/export/trait-heads-v1-outputs.npz \
  --out <runs>/trait-heads-1/export/trait-heads-v1-ranking.json
```

One model, three softmax heads on the traits-v2 MobileNetV2 backbone (`trait_training.py`); a
photo trains every head its accession has a state for, with loss weight 0 on the others. The
run was first 15 + 10 epochs, then resumed to 15 + 20 because validation loss was still
falling; the checkpoint with the best total validation loss (epoch 29, 1.887) was exported.
Fine-tuning beat the frozen heads on validation for grain colour only (0.702 against 0.671);
glume and panicle were level. The heads are found in the TFLite file by matching each to the
output whose top-1 agrees with the float head (`match_heads_to_outputs`); the JSON records
each head's `outputIndex`.

Test, INT8 with its validation temperature (gate: `TraitGateSettings`, set before any head was
scored: accuracy >= 0.70, >= 0.10 over the better of the majority and planting baselines,
macro recall >= 0.50, ECE <= 0.05, |float - INT8| <= 0.02):

| Head (states) | Test photos | Accuracy | Macro recall | ECE before / after T | Float | Majority | Planting | Gate |
|---|---|---|---|---|---|---|---|---|
| glumeColour (1-6) | 658 | 0.588 | 0.352 | 0.096 / 0.040 | 0.590 | 0.460 | 0.562 | missed: accuracy, margin 0.026, macro recall |
| grainColour (1-5) | 850 | 0.668 | 0.464 | 0.081 / 0.038 | 0.692 | 0.451 | 0.491 | missed: accuracy, macro recall, INT8 delta 0.024 |
| panicleCompactnessAndShape (1, 8, 9, 10) | 509 | 0.676 | 0.537 | 0.137 / 0.057 | 0.680 | 0.487 | 0.587 | missed: accuracy, margin 0.088, ECE |

Per-state recall, support and confusion are in `trait-heads-v1-report.txt`. In short: glume
Purple and Black are read (0.70, 0.71), Sienna, Mahogany and Red are not (0, 0.14, 0.17);
grain White 0.84, Brown 0.69, Red 0.53, Yellow 0.27, Buff 0; panicle semi-compact elliptic 0.90
and lax 0.71, compact oval 0.53, compact elliptic 0.01 (answered as semi-compact elliptic).
The looser criterion in `docs/architecture/model-status.md` (+0.10 over majority, INT8 within
0.02) would pass glume and panicle; the R6 gate above is the one that decides.

### Trait-first ranking check (`trait_ranking.py`)

The heads' test outputs through naive Bayes as `shared/reasoning` computes it (soft evidence
sum_s P(s | class) r(s), the 0.01 floor on readings and rows). Race tables and prior from
training accessions; the race answer rule chosen on validation for 80% coverage; 1,032 test
photos with a scored race. "Oracle" reads the accession's own GRIN states instead of the
heads: the ceiling of a perfect reader of the same traits.

| Readings | Race top-1 | Top-3 | Coverage | Selective acc. | Mean group | Accession top-1 / top-10 / top-100 (8,956 candidates) |
|---|---|---|---|---|---|---|
| heads (3 traits) | 0.456 | 0.678 | 0.836 | 0.665 | 2.38 | 0.001 / 0.011 / 0.075 |
| GRIN oracle, same traits | 0.441 | 0.681 | 0.934 | 0.641 | 2.26 | 0.013 / 0.100 / 0.338 |
| GRIN oracle + 100-seed weight | 0.450 | 0.731 | 0.837 | 0.685 | 2.09 | 0.032 / 0.172 / 0.478 |
| race-v1 (direct race head) | 0.558 | | 0.797 | 0.768 | 1.78 | |

Even perfect readings of these traits leave race identification well below the direct race
model, and exact-accession matching is not usable (accessions share trait profiles; risk R1).
Accession matching uses every labelled GRIN accession as the table, the test accession
included, as a genebank table would hold it; no image of a test accession was trained on.

### What would close the gap

Glume colour and compact-elliptic panicles are small details in a whole-board 224 px photo;
crops of the panicle and of the grain (the app's own photo types) and a colour card would help
more than more epochs. A second GRIN reading per accession would also measure label agreement,
the ceiling these heads are scored against.

## External check: MFWD (traits-v2, 2026-10-30)

An independent check of the shipped species gate (`traits-v2`, run v2-3) on a source it
never saw: the **Moving Fields Weed Dataset** (MFWD). Credit: Genze, N., Vahl, W.K., Groth,
J. et al. *Manually annotated and curated Dataset of diverse Weed Species in Maize and Sorghum
for Computer Vision.* Sci Data 11, 109 (2024), <https://doi.org/10.1038/s41597-024-02945-6>,
CC BY 4.0; code at <https://github.com/grimmlab/MFWD> (MIT). This is a **domain-shift
check, not a ship gate**, and it is evaluation only: no MFWD photo is in any manifest or split.

**What MFWD is.** Top-down greenhouse photos (2454 x 2056) of trays of seedlings and young
plants, taken many times a day, with a box per plant in `gt.csv`. Every plant is at the
seedling stage (cotyledon to about five leaves, on dark potting soil). The app's photos are
leaves, panicles and grain on a board, and the training sorghum is mostly field plants,
panicles, grain and diseased leaves. So MFWD tests a photo type the app does not ask for. Read
the numbers as "how the gate behaves far outside its domain", not as app accuracy.

**Method** (`sorghum_model/mfwd.py`, commands `mfwd-predict` and `mfwd-report`):

- Sample (13.1 GB of jpeg zips, 141 trays): 30 sorghum trays (5 for each of the 6
  varieties, evenly spaced tray ids), 40 of 76 maize trays (both varieties), every tray of the
  grass weeds ECHCG, AGRRE, ALOMY and POAAN, and 2 trays each of the broadleaf weeds CHEAL,
  SOLNI, VIOAR, GALAP, ARTVU and STEME. Trays hold other species too, and every annotated plant
  in a downloaded tray is scored. The unidentified "Weed" label is skipped.
- Crop: a square around each box, with 10% of its long side as margin on every side, shifted
  to stay inside the photo. Then the app's preprocessing: centre square (a no-op here), bilinear
  resize to 224, uint8 input. **Size rule:** boxes with a long side under 64 px are skipped
  for every species. MFWD boxes start at about 20 px, which is a blur after upscaling
  (`MfwdEvaluationSettings`).
- Decision: the INT8 TFLite model (TF 2.17 runtime, 2 threads), softmax with the metadata's
  temperature (1.685), then the app's rule from `SpeciesGate.kt`: "sorghum" when P(sorghum)
  >= 0.199, otherwise not sorghum, unsure or no plant (`SpeciesDecisionSettings` equals the
  Kotlin defaults). Only "sorghum" counts as a positive.
- Growth stage: MFWD publishes no sowing date, so stage is **days since the tray's first
  annotated photo** (about emergence), in weekly bins.
- Plants: MFWD tracks each plant over many photos (`track_id`). A plant is called sorghum when
  more than half its crops are. Per-stage and per-size plant rates use only that bin's crops.

**Results** (30,877 crops of 1,478 plants):

| Level | Accuracy | Precision | Recall | n |
|---|---|---|---|---|
| Per photo (crop) | 0.666 | 0.439 | 0.489 | 30,877 (9,066 sorghum) |
| Per plant | 0.737 | 0.146 | 0.402 | 1,478 (132 sorghum) |

Precision and accuracy depend on this sample's species mix. The rates per group below do not.

| Group | Crops | Plants | Called "sorghum", per photo | per plant |
|---|---|---|---|---|
| Sorghum (6 varieties; recall) | 9,066 | 132 | **0.489** | **0.402** |
| Maize (ZEAKJ, ZEALP) | 2,087 | 142 | **0.413** | **0.430** |
| Grass weeds (ECHCG, AGRRE, ALOMY, POAAN) | 16,571 | 1,069 | **0.210** | **0.182** |
| Broadleaf weeds | 3,153 | 135 | 0.420 | 0.393 |

False "sorghum" per code (photo / plant): ECHCG 0.320 / 0.313, ALOMY 0.218 / 0.190, AGRRE
0.166 / 0.107, POAAN 0.136 / 0.069, ZEALP 0.476 / 0.515, ZEAKJ 0.345 / 0.205. Sorghum recall
by variety ranges from 0.440 (SORFR) to 0.595 (SORHA) per photo.

By growth stage, the share called sorghum per photo (per plant):

| Days since first photo | Sorghum (recall) | Maize | Grass weeds |
|---|---|---|---|
| 0-6 | 0.912 (0.940) | 0.529 (0.553) | 0.394 (0.404) |
| 7-13 | 0.895 (0.938) | 0.353 (0.247) | 0.224 (0.171) |
| 14-20 | 0.556 (0.557) | 0.135 (0.000) | 0.147 (0.118) |
| 21-27 | 0.304 (0.233) | 0.900 (0.500), 20 crops | 0.133 (0.123) |
| 28-34 | 0.227 (0.175) | 2 crops | 0.155 (0.171) |
| 35+ | 0.178 (0.061), 1,054 crops | none | 0.134 (0.079) |

By box size (long side), the share called sorghum per photo: sorghum 0.954 (64-127 px), 0.975
(128-255), 0.457 (256-511), 0.078 (>= 512); grass weeds 0.512, 0.219, 0.045, 0.018; maize
0.521, 0.520, 0.544, 0.275; broadleaf weeds 0.800, 0.479, 0.105, 0.010.

**Worst confusions.**

1. **Small seedlings of any species are called sorghum.** Below 128 px, 95% of sorghum is
   called sorghum, but so are 51% of grass weeds, 52% of maize and 80% of broadleaf weeds. At
   that size the gate does not separate species. It says "sorghum" to a small green shoot.
2. **Sorghum with three or more leaves, seen from above, is missed.** At >= 512 px only 7.8%
   is called sorghum. Across all sorghum crops the top class is maize for 4,424 of 9,066,
   johnson grass for 1,858 and sorghum for only 2,770.
3. **Maize coleoptiles and first leaves** are called sorghum in 41% of maize crops (ZEALP
   48%). Maize is the dangerous look-alike. Most of the other 59% are named as maize
   (1,015 crops).

**Conclusion.** Outside its domain (top-down greenhouse seedlings), the species gate does not
tell sorghum from maize or from grass weeds: sorghum recall is 0.49 and maize false "sorghum"
is 0.41. This does not contradict the in-domain test result (0.932). It shows the gate must
not be trusted on seedlings, and that a photo of a seedling must not reach cultivar matching
on the gate's word alone. If the app is ever meant to take seedling photos, it needs
top-down seedling training data (MFWD's licence allows that, but then MFWD can no longer be
the external check), or a capture rule that refuses them. Predictions and the full report:
`/Volumes/LaCie/sorghum-model/data/external/mfwd/eval-traits-v2/` (not in git).

```sh
# TF 2.17 environment (see "Workflow"); data under data/external/mfwd/raw (gt.csv, jpegs/<EPPO>/<tray>.zip).
sorghum-model mfwd-predict --ground-truth .../raw/gt.csv --jpegs-dir .../raw/jpegs \
  --model-dir /Volumes/LaCie/sorghum-model/runs/v2-3/export --version 2 \
  --out .../eval-traits-v2/predictions.csv --threads 2
sorghum-model mfwd-report --predictions .../eval-traits-v2/predictions.csv --out .../eval-traits-v2/report.json
```

## Setup

Needs [uv](https://docs.astral.sh/uv/). TensorFlow needs Python 3.11 or 3.12.

```sh
cd model
uv sync --python 3.12                 # data tools and tests (small)
uv sync --python 3.12 --extra train   # adds TensorFlow 2.20 (~1.5 GB) for train
uv sync --python 3.12 --extra export  # TensorFlow 2.17 for export (a separate environment)
uv sync --python 3.12 --extra review  # adds PyTorch + open_clip for review-labels
uv run pytest
```

`review-labels` downloads BioCLIP 2's weights (~1.7 GB) into `HF_HOME` on first use. Keep
`HF_HOME`, `UV_CACHE_DIR` and `TMPDIR` on the data drive if the system disk is small.

## Workflow

Run all commands from `model/`. Photos go to `model/data/` (git-ignored), or to another
disk with `--data-root`. Manifests in
`model/manifests/` and the split in `model/splits/` **are committed**, so anyone can rebuild
the same dataset.

```sh
# 1. Download from the photo APIs (about 1 request/second each; resumable per class).
uv run sorghum-model inat-download
uv run sorghum-model gbif-download
uv run sorghum-model commons-download
FLICKR_API_KEY=... uv run sorghum-model flickr-download

# 2. Download and import the public datasets (licence checked from their API first).
uv run sorghum-model mendeley-import sorghum-weed
uv run sorghum-model mendeley-import sorghum-disease
uv run sorghum-model figshare-import grainset-sorghum
uv run sorghum-model figshare-import grainset-maize

#    Add a folder of our own labelled photos. Put it under the data root first, with one
#    subfolder per plant, plot or accession, so photos of one plant never cross splits.
uv run sorghum-model import-folder data/team/pearl_millet \
    --class pearl_millet --source team-photos --license cc-by \
    --attribution "Sorghum project team" --annotator "<name>" --labelled-on 2026-11-02

#    Verify the unreviewed Commons/Flickr labels with BioCLIP 2 (needs the review extra).
uv run sorghum-model review-labels

# 3. Split by group (iNaturalist observer, plot or accession), never by image. Verified
#    labels only; near-duplicates across sources are merged into one group or dropped.
uv run sorghum-model split

# 4. Train: frozen backbone, then fine-tune; keeps the best validation loss. Every epoch is
#    logged to <run-dir>/history.csv with its weights; after a crash, add --resume to
#    continue from the last finished epoch. Decoded 224 px inputs are cached in
#    <run-dir>/input-cache (about 5 GB), so only the first epoch reads the photos.
uv run sorghum-model train --run-dir runs/species-v1

# 5. Quantize, check parity, calibrate, then write the model, metadata and fixtures.
#    Run it in the `export` environment (TensorFlow 2.17); export refuses any other version.
uv run --extra export sorghum-model export --run-dir runs/species-v1 --version 1 \
    --out-dir runs/species-v1/export \
    --fixtures-dir ../shared/src/commonTest/resources/species
```

## How the pieces fit

Every command is a subcommand of `sorghum-model` (`sorghum_model/cli.py`). The CLI only
parses arguments, wires modules together and prints reports; the rules live in the modules
below. Modules are grouped by pipeline stage, in the order the stages run.

**Shared by every stage**

| Module | Job |
|---|---|
| `settings.py` | Every tunable value, with its reason and range checks |
| `species_classes.py` | Class list, order, iNaturalist taxa, GBIF taxa and Commons categories |
| `manifest.py` | One row per photo: path, class, licence, attribution, label provenance, sha256; licence policy |
| `downloads.py` | User-Agent, request pacing, retries, resumable checksum-verified downloads |
| `preprocessing.py` | EXIF upright, centre square crop, bilinear resize to 224 px |

**1. Species photo sources** (one manifest per source, `manifests/species-<source>.csv`)

| Module | Command | Job |
|---|---|---|
| `inat.py` | `inat-download` | Research-grade iNaturalist photos |
| `gbif.py` | `gbif-download` | Human-identified GBIF occurrence photos, per-photo licence check |
| `commons.py` | `commons-download` | Wikimedia Commons category photos, licence from `extmetadata` |
| `flickr.py` | `flickr-download` | Flickr search photos for `no_plant` (needs `FLICKR_API_KEY`) |
| `mendeley.py` | `mendeley-import` | SorghumWeedDataset and Sorghum Disease Image Dataset |
| `figshare.py` | `figshare-import` | GrainSet sorghum and maize kernel archives |
| `dataset_layout.py` | (used by the two above) | Maps public-dataset files to `<class>/<group>/<file>` |
| `local_import.py` | `import-folder` | Folders of public-dataset or team photos; an annotator is required |
| `label_review.py`, `bioclip_classifier.py` | `review-labels` | BioCLIP 2 zero-shot review of unreviewed labels |

**2. Species split**

| Module | Command | Job |
|---|---|---|
| `splits.py` | `split` | Hash-based split by group; new photos never move an existing group |
| `near_duplicates.py` | `split` | dHash near-duplicates across sources, merged into one group or dropped |

**3. Species training** (`train` extra, TensorFlow 2.20)

| Module | Command | Job |
|---|---|---|
| `train.py` | `train` | Keras MobileNetV2, class-balanced weights, light augmentation, input cache, resume |
| `training_history.py` | `train --resume` (also race and trait training) | Per-epoch history a resumed run continues from |

**4. Quantization, export and bundle** (`export` extra, TensorFlow 2.17)

| Module | Command | Job |
|---|---|---|
| `export.py` | `export` | INT8 conversion, float-vs-INT8 parity, temperature, threshold, fixtures |
| `calibration.py` | `export` (and every export below) | Temperature fit, ECE, sorghum threshold choice |
| `quantization.py` | `export` (and every export below) | Round-half-up input quantization and the logit step for parity fixtures |
| `ship_bar.py` | `export` | The export ship bar check |
| `metadata.py` | `export`, `bundle-heads` | Builds and validates `traits-vN.json` |
| `model_bundle.py`, `bundle_export.py` | `bundle-heads` | Structural merge of two INT8 models into one file with one output each; traits-v3 metadata and fixtures (ADR-0012) |

**5. Cultivar data: GRIN photos, descriptors and race labels**

| Module | Command | Job |
|---|---|---|
| `grin.py` | `grin-download` | GRIN-Global image studies: parses study pages, downloads the photos |
| `grin_descriptors.py` | `grin-descriptors` | Race and trait observations per accession and planting, mapped to IBPGR states; page cache |
| `cultivar_manifest.py` | `grin-download`, `cultivar-split` | Cultivar manifest format, `accession_split` and `planting_split` |
| `cultivar_races.py` | `cultivar-split` | One scored race per accession, or the reason it has none |
| `cultivar_reconciliation.py` | `cultivar-split` | Summary that the split, GRIN listings and descriptors add up |
| `frontiers_races.py` | `race-crosswalk` | Reads the Frontiers 2023 race panel (Table 1) |
| `grin_accessions.py` | `race-crosswalk`, `core-shortlist` | Finds a GRIN accession by another genebank's number; reads its passport and seed availability |
| `race_crosswalk.py` | `race-crosswalk` | Matches Frontiers samples to GRIN accessions and compares their races |
| `race_label_cleaning.py` | `race-label-clean` | Confirmed-label rule and fallback weights for basic-race training (ADR-0013) |
| `core_shortlist.py` | `core-shortlist` | Ranked core accessions per basic race to request as seed for the type test |

**6. Race model** (train and export extras as above)

| Module | Command | Job |
|---|---|---|
| `race_photos.py` | `race-train`, `race-export`, `bundle-heads` | Photos with a scored race, joined with their `accession_split` |
| `race_training.py` | `race-train` | Race head on the traits-v2 backbone |
| `race_export.py` | `race-export` | INT8 export, answer-rule choice on validation, one test scoring |
| `race_evaluation.py` | `race-export`, `bundle-heads`, `trait-ranking` | Group answers ("unrecognized" allowed), coverage, selective accuracy, planting shortcut check |

**7. Trait heads**

| Module | Command | Job |
|---|---|---|
| `cultivar_traits.py` | `trait-labels`, `trait-train`, `trait-export`, `trait-ranking` | Per-accession trait labels from GRIN descriptors, exclusions, head states |
| `trait_training.py` | `trait-train` | Multi-head trait model training |
| `trait_export.py` | `trait-export` | INT8 export, per-head temperature and the R6 gate |
| `trait_evaluation.py` | `trait-export` | Trait head scores, baselines, the R6 gate, TFLite output matching |
| `trait_ranking.py` | `trait-ranking` | Offline naive Bayes over trait readings (race and accession ranking) |

**8. External evaluation**

| Module | Command | Job |
|---|---|---|
| `mfwd.py` | `mfwd-predict`, `mfwd-report` | Species gate on MFWD greenhouse trays, a dataset never trained on (domain shift) |

### Contract with `shared/`

- **Input:** 224 x 224 RGB, uint8. `shared/` crops the centred square, resizes bilinearly,
  then quantizes each 0-255 value with `q = v / scale + zeroPoint`, rounding half up
  (Kotlin `roundToInt`; Python matches with `floor(x + 0.5)`), taking both from
  `input.quantization` in the JSON. The backbone's own normalization is inside the model.
- **Fixtures:** `expected.json` has a top-level `logitStep`, the quantization step of the
  species logits (scale of the int8 tensor feeding the final DEQUANTIZE, or of an int8
  output). It is always present, because the iOS parity test checks each logit within
  2 x logitStep. If the model has no int8 logit tensor, `logitStep` holds (and
  `logitParityMaxDelta` repeats) the
  largest float-vs-INT8 logit difference on the test split. `logitToleranceSource` says which.
- **Output:** one float logits vector per head, at the head's `outputIndex` (`headOrder` lists
  them). Species logits follow the class order in `heads.species.classes`. The experimental
  basic-race logits (traits-v3 output 1) follow `heads.basicRace.races`, and `shared/` applies
  its `answerRule` in `readBasicRace`.
- **Decision:** `shared/species` applies `softmax(logits / temperature)` and continues only
  when P(sorghum) >= `sorghumThreshold`. The threshold is the most accurate one on
  validation with at least 95% sorghum precision (`ExportSettings`, an assumption).

### ML hygiene this code enforces

- Splits by group, never by image; the split manifest is committed.
- Unverified labels are excluded: `label_status` must be `verified` for split, train and
  export; imports need an annotator.
- INT8 is compared with float per head on the test split, and the numbers go into the
  metadata.
- The temperature is fitted after quantization, on validation; ECE is reported before and
  after.
- Bump N whenever weights, class order, preprocessing or tables change.
