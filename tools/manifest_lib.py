"""Manifest bookkeeping for the Godot art pipeline.

`assets/manifest.data.json` is the machine-readable source of truth. Pipeline
runs update it directly; Godot's exporter reads the same data file.
"""

import json
import os

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA_PATH = os.path.join(REPO_ROOT, 'assets', 'manifest.data.json')

SECTIONS = [
    'sprites', 'sprites_1bit', 'scenes', 'icons', 'atmosphere', 'design', 'luma', 'journey',
    'audio',
]


def load_data():
    if os.path.exists(DATA_PATH):
        with open(DATA_PATH, 'r', encoding='utf-8') as fh:
            return json.load(fh)
    return {section: {} for section in SECTIONS}


def save_data(data):
    with open(DATA_PATH, 'w', encoding='utf-8') as fh:
        json.dump(data, fh, indent=1, sort_keys=True)
        fh.write('\n')


def add_entry(data, section, name, entry):
    data.setdefault(section, {})[name] = entry


def update(section, name, entry):
    """Add one entry to the data file and persist it."""
    data = load_data()
    add_entry(data, section, name, entry)
    save_data(data)
