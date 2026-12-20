# HowToGo — Round 4 report

Branch: `opencode-round4` (created from `opencode-round3` at `e34aced`).
`main` is never touched and stays at `bbcb713`.

## Round 4 checklist

Each item is marked only after its step builds, the full test suite passes and
the step commit exists.

- [x] **Step 1 — Decision log and settings.** Record one row per shown list and
  pick with the coarse origin/destination cell, every offered option and its
  features, chosen option, prior first rank and override flag. Keep a local JSON
  file with a rolling 2000-decision cap, migrate old `TravelEvent` rows as
  chosen-only affinity data, and add Settings > Personalisation (on/off, reset
  learned data, delete history). Tests cover logging, the cap, migration and
  reset.
- [x] **Step 2 — One context and feature vector.** Define `JourneyContext` and
  `JourneyFeatures` shared by training and ranking, including time, coarse
  location, walk access, relative option features, mode one-hots and
  location/time-conditioned affinity. No global mode-popularity feature. Test
  the same journey at two origins produces different location features.
- [x] **Step 3 — Logical rule layer.** `PersonalisationPolicy` owns every
  threshold; compute the reasonable set before learning; keep the fastest option
  visible; allow only reordering within that set; add the strong-habit rule and
  bounded exploration. Tests cover bus-lover/metro-nearby, no-metro and
  never-promote-a-15-minute-slower-habit.
- [x] **Step 4 — On-device learner.** Build the updatable Core ML model script
  or the Swift online learner fallback behind `PreferenceScorer`, retrain in the
  background after a small batch, blend prior and learned scores with
  `w = min(0.7, decisions / 60)`, validate on a holdout and keep the prior if the
  learner does not win. Deterministic tests cover a morning-metro/evening-bus
  user, no drift to a much slower bus, and reset.
- [x] **Step 5 — Explainable UI.** The first item stays “best for you” with a
  reason badge from the largest contributing features; show “Learning your
  preferences: N trips” until about 20 decisions; Settings toggle/reset; off
  means sensible/fastest ranking; overrides are recorded as strong negatives for
  the suggestion and positives for the choice.
- [x] **Step 6 — Offline replay and finish.** Replay a synthetic decision log,
  assert top-1 agreement and average extra minutes of the first suggestion
  versus fastest stays under a small bound, run the full suite, update
  `README.md`, and finish this report.
- [x] **Privacy and scope.** All learning data stays on the phone; no server,
  analytics or upload; the coarse ~150 m cell and zone are the only persisted
  location; personalisation can never promote an option outside the reasonable
  set.
- [x] **Branch discipline.** One commit per step, build and tests pass after
  every step, failed steps are reverted and documented, and only
  `opencode-round4` is pushed.

## Environment

- Xcode 27.2, iPhone 18 Pro simulator
  (`D2500FA1-EF95-4868-9585-82FC12DAC0E3`), watchOS simulator
  (`3662207C-D05E-4615-85F8-9505F99075F0`), watch scheme `HowToGoWatch`.
- Full test command:
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project HowToGo.xcodeproj -scheme HowToGo -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' -derivedDataPath build CODE_SIGNING_ALLOWED=NO test`

## Step 1 — Decision log and Settings

### What changed

- `Sources/Features/DecisionLog.swift` stores `JourneyDecision` rows as JSON in
  the app's private Application Support directory. A decision keeps the coarse
  `JourneyCell` (about 150 m) for origin/destination plus a ~1 km zone id, every
  offered `JourneyOptionSnapshot`, the chosen option, the system first-ranked
  option, the suggested option, the override flag and whether the row was
  migrated from the old history.
- The log keeps the newest 2000 decisions with rolling deletion. Writes are
  atomic; a failed write never affects planning.
- Old `travel_history_v1` rows are decoded once with the encoder strategy they
  were written with and imported as chosen-only legacy rows. They are used for
  time affinity/migration evidence but never as negative training examples.
- `AppModel.selectJourney` and starting/following a journey record the decision
  once per shown list. Auto-previewing the first offer is not a decision.
- `SettingsView` adds Personalisation: on/off, reset learned data, delete all
  history, a trip counter and privacy copy. Settings is reachable from the map
  header.

### Evidence

- `Tests/DecisionLogTests.swift`: round-trip of shown options/chosen/override,
  rolling cap and reload, one-time legacy migration, reset keeping history but
  stopping training, delete removing the file/legacy key/reset marker, toggle
  persistence, and coarse-cell rounding.
- Full suite: `Executed 103 tests, with 0 failures (0 unexpected)`.

## Step 6 — Offline replay

### What changed

- `Sources/Features/PersonalisationReplay.swift` replays decision rows with the
  same reasonable-set limits and the same `PreferenceScorer` blend used by the
  app. It reports top-1 agreement (first suggestion equals the real choice) and
  average extra minutes of the first suggestion versus the fastest option.
- `Tests/PersonalisationReplayTests.swift` builds a deterministic 60-decision
  morning-metro/evening-bus log, trains on the first 40, replays the last 20 and
  asserts top-1 agreement is at least 0.8 and average extra minutes stays at or
  below 3. A second test confirms the replay's reasonable set excludes a
  15-minute slower bus.
- `README.md` now documents the decision log, shared features, rule layer,
  on-device learner, the bounded blend, the holdout, reset, privacy and why
  Create ML / `MLUpdateTask` is not used inside the app.

### Evidence

- `Tests/PersonalisationReplayTests.swift`: replay on the synthetic log passes
  with the extra-time bound enforced.
- Full suite: `Executed 121 tests, with 0 failures (0 unexpected)`.

## Step 5 — Explainable UI and overrides

### What changed

- The first reasonable option is marked “Best for you”. `DirectionsView` and
  the map trip card also show a short reason taken from the largest positive
  feature contribution versus the fastest option: “Fastest”, “Shorter walk”,
  “Fewer changes”, “Metro is faster from here”, “You usually take this here”,
  “You usually take this line here”, etc. A validated learned model’s weights
  are used for the explanation; otherwise the hand prior is used.
- The journey list shows “Learning your preferences: N trips” while
  personalisation is on and fewer than 20 real decisions exist.
- Settings already provides on/off, reset and delete. Turning personalisation
  off removes the personalised first badge and returns the fastest/sensible
  order.
- Overrides are folded into training with a stronger negative gradient for the
  suggested option; the chosen option remains the positive example.

### Evidence

- `Tests/PersonalisationPolicyTests.swift` checks the reason selector chooses
  the largest contributing feature and never invents a habit reason from zero
  affinity.
- Full suite: `Executed 119 tests, with 0 failures (0 unexpected)`.

## Step 4 — On-device learner

### What changed

- `OnDevicePreferenceLearner` is a small softmax logistic model over the same
  `JourneyFeatures` vector. The chosen option is the positive example and every
  other shown option is a negative. It uses SGD with a small learning rate and
  L2, trains for 60 deterministic epochs and never shuffles.
- **Why the Swift learner instead of `MLUpdateTask`:** Create ML is
  macOS-only and is not linked into the app. The existing bundled Core ML model
  is a fixed hand-weighted logistic layer, not an updatable model with training
  inputs. Producing and validating an updatable Core ML model would require a
  Core ML tools pipeline plus an on-device update loop that cannot be exercised
  by this project's simulator tests. The round explicitly allows the online
  logistic fallback, so the app uses it behind the same `PreferenceScorer`
  interface and documents the limit.
- The learner starts from the hand weights, retrains in a detached background
  task after `PersonalisationPolicy.retrainEveryDecisions` (5) new decisions and
  persists to the app's private Documents directory. A bundled model is still
  preferred for the prior; the learned file is an additive component.
- Final score is `(1 - w) * prior + w * learned`, with
  `w = min(0.7, trainingDecisions / 60)`. The last 20% of decisions is held out;
  the learned component is only enabled when it beats the prior on that
  holdout. Otherwise `blendedScore` returns the prior unchanged.
- Reset deletes the learned file and restores the prior. Personalisation off
  ignores the learner entirely.

### Evidence

- `Tests/OnDevicePreferenceLearnerTests.swift`: a deterministic 40-decision
  morning-metro/evening-bus user is learned and validates above the prior; the
  blend is bounded by 0.7; contradictory choices leave the prior in place;
  reset removes weights and returns the prior; persistence reloads the model and
  waits for the next five-decision batch.
- `Tests/PersonalisationPolicyTests.swift` keeps a 15-minute slower bus outside
  the reasonable set even when the learned score would like it.
- Full suite: `Executed 117 tests, with 0 failures (0 unexpected)`.

## Step 3 — Logical rule layer

### What changed

- `PersonalisationPolicy` now owns the reasonable-set limits (regret
  `max(10 min, 25%)`, first/total walking limits, transfers ≤ fewest + 1), the
  strong-habit thresholds (8 min and 30%, or a long habitual first walk), the
  exploration streak/window and every future learner constant.
- `RoutePlanner.rank` filters to the reasonable set before scoring. The fastest
  option is always kept and cannot be dropped by the six-item display cap.
  Personalisation may move a different reasonable option to the top, but it can
  never promote an option outside the set.
- A strong habit is corrected only when another option is decisively better;
  then only that option and options within 3 minutes remain. Otherwise scores
  order the reasonable set.
- Exploration starts only after the habitual mode has led four times in a row,
  only when an alternative is within 3 minutes, and only about once per ten
  logged decisions. `JourneyDecision.wasExploration` records it.
- With personalisation off, or fewer than three real decisions, the fastest
  option leads exactly like the sensible/fastest list.

### Evidence

- `Tests/PersonalisationPolicyTests.swift`: large-regret/long-walk/extra-change
  options are outside the reasonable set; fastest survives soft failures;
  bus-lover with a decisively better metro gets metro first; no metro nearby
  keeps the bus; a 15-minute slower habit is never promoted; cold start and off
  keep the fastest first; exploration fires only inside the 3-minute window.
- Full suite: `Executed 112 tests, with 0 failures (0 unexpected)`.

## Step 2 — Shared context and features

### What changed

- `Sources/Features/JourneyFeatures.swift` defines `JourneyContext` and the
  fixed-order `JourneyFeatures` vector. Context holds the transient exact
  coordinates, distance, nearest stop per mode, walk access, available modes and
  frequent/saved-place flags; only coarse cells are persisted.
- The vector covers hour sin/cos, weekend, minutes until departure, distance,
  nearest stop per mode, walk to first stop, available-mode count, frequent
  origin/saved destination, absolute total/wait/ride/walk/transfers, relative
  extra minutes/walk/transfers versus the best option in the same list, mode
  one-hots, and origin/destination/time-conditioned mode and line affinity plus
  line recency. There is deliberately no global mode-use count.
- `JourneyContext.make` scans only stops within walking reach once and
  intersects them with each route direction, rather than measuring every stop.
- `RoutePlanner.plan`/`rank` and `AppModel` now build the same context and score
  options with `PreferenceScorer.priorScore(JourneyFeatures)`. Decision snapshots
  store the exact same vector, so training and ranking cannot drift.
- Real MapKit walking minutes already stored on a refined journey leg are used
  by the walk-access feature when available; the contextual override
  `withWalkingMinutesToFirstStop` is available for callers that measured the
  access walk themselves.

### Evidence

- `Tests/JourneyFeaturesTests.swift`: the same journey from two origins gives
  different bus-stop/distance/vector values; relative features use the best
  option in the same list; mode and line affinity are conditioned on the origin
  zone and time; migrated legacy rows contribute to time affinity but not
  location affinity.
- Full suite: `Executed 103 tests, with 0 failures (0 unexpected)`.
