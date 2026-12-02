"""Builds the on-device image model (MobileNetV2 1.0 backbone; species, basic-race and trait
heads) and its metadata, plus the data tools behind it.

Start with `model/README.md`: "Workflow" lists the commands in the order they run, and "How
the pieces fit" maps every module to its pipeline stage and its `sorghum-model` subcommand
(`cli.py`). Tunable values and the reasons for them are in `settings.py`.
"""
