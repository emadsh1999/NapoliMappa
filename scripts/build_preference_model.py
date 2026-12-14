#!/usr/bin/env python3
"""Build the Core ML preference model bundled with Napoli Mappa.

The model scores a journey offer for a user. Its inputs combine the offer
(wait/ride/walk time, transfers) with personal affinities learned on device
from the user's previous trips (mode/route/stop, familiarity, recency).

Affinities are computed in Swift from on-device history and injected as
features, so the same bundled model becomes personalised without needing
network access or a training server. Weights can be updated and the model
regenerated if we later collect aggregate training data.

Usage: python3 scripts/build_preference_model.py
"""

import os

import numpy as np
from coremltools.models import MLModel
from coremltools.models import datatypes
from coremltools.models.neural_network import NeuralNetworkBuilder

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_PATH = os.path.join(ROOT, "Resources", "PreferenceModel.mlmodel")

FEATURES = [
    "hour_sin",
    "hour_cos",
    "is_weekend",
    "mode_affinity",
    "route_affinity",
    "stop_affinity",
    "familiarity",
    "wait_norm",
    "ride_norm",
    "walk_norm",
    "transfers",
    "recency",
]

# Hand-tuned prior: personal history dominates, penalise waiting/walking.
WEIGHTS = np.array([
    0.0,   # hour_sin
    0.0,   # hour_cos
    0.1,   # is_weekend
    1.1,   # mode_affinity
    1.5,   # route_affinity
    1.0,   # stop_affinity
    0.5,   # familiarity
    -0.9,  # wait_norm
    -0.6,  # ride_norm
    -0.7,  # walk_norm
    -0.5,  # transfers
    0.6,   # recency
], dtype=np.float32).reshape(1, len(FEATURES))

BIAS = np.array([-0.9], dtype=np.float32)


def main():
    input_features = [("features", datatypes.Array(len(FEATURES)))]
    output_features = [("preference", datatypes.Array(1))]

    builder = NeuralNetworkBuilder(input_features, output_features, mode=None)
    builder.add_inner_product(
        name="linear",
        W=WEIGHTS,
        b=BIAS,
        input_channels=len(FEATURES),
        output_channels=1,
        has_bias=True,
        input_name="features",
        output_name="logit",
    )
    builder.add_activation(
        name="sigmoid",
        non_linearity="SIGMOID",
        input_name="logit",
        output_name="preference",
    )

    model = MLModel(builder.spec)
    model.save(OUT_PATH)
    print(f"→ wrote {OUT_PATH} with {len(FEATURES)} features")


if __name__ == "__main__":
    main()
