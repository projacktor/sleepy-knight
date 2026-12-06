"""Stage 7 delivery tuning: import compression policy and output pruning.

Two exporter-owned post-passes live here. They operate on the generated
``godot_assets/`` pack (the folder the Godot project links as
``res://assets/``) and are invoked through ``export_all.py``::

    python3 tools/godot_export/export_all.py --only import_settings
    python3 tools/godot_export/export_all.py --only prune

``prune`` also runs at the end of every rebuild (full or ``--only``), so
regenerating the pack never brings the dead outputs back.

``import_settings`` rewrites the Godot ``*.import`` sidecars for the
allow-listed painted illustrations so the next ``godot --import`` stores them
as lossy WebP (``compress/mode=1``) instead of lossless (``compress/mode=0``).
The allow-list is deliberately narrow: pixel art, the UI kit, icons, item
art, hero/Luma-tutorial sprites, 1-bit e-ink art and anything with hard 1 px
edges stay lossless. Mipmaps stay off everywhere.

``prune`` deletes exporter outputs that are proven unreferenced, their
``.import`` sidecars and their animation sidecars, and removes the matching
``manifest.json`` entries so the Art Gallery and the manifest smoke tests see
a consistent pack.

Both passes only touch generated outputs. The sources under ``assets/`` and
``docs/`` are never modified, and ``godot_assets/sprites/**`` is skipped by
pruning because the hero sprite rig is owned by another branch.
"""

import json
import os

# Chosen after the Phase 2 benchmark: 0.8 keeps every painted asset visually
# clean at 3x nearest, while 0.7 starts softening Luma's alpha edges.
DEFAULT_QUALITY = 0.8

# Painted illustrations only. Anything with hard pixel edges is excluded.
LOSSY_PAINTED = (
    # Full-screen painted backgrounds.
    'backgrounds/cloud_curtain.png',
    'backgrounds/death.png',
    'backgrounds/mosaic.png',
    'backgrounds/night_bad.png',
    'backgrounds/night_good.png',
    'backgrounds/night_missed.png',
    'backgrounds/night_perfect.png',
    'backgrounds/night_terrible.png',
    'backgrounds/tether.png',
    # Luma fullscreen scenes: background plus the hand-cut character/ambient
    # sheets. Their hard UI edges live in the code-drawn kit, not in these.
    'luma/morning/background.png',
    'luma/morning/env_candle.png',
    'luma/morning/env_fire.png',
    'luma/morning/luma_blink.png',
    'luma/morning/luma_talk.png',
    'luma/tavern_question/background.png',
    'luma/tavern_question/env_candle.png',
    'luma/tavern_question/env_fire.png',
    'luma/tavern_question/luma_blink.png',
    'luma/tavern_question/luma_talk.png',
    'luma/tavern_result/background.png',
    'luma/tavern_result/env_candle.png',
    'luma/tavern_result/env_fire.png',
    'luma/tavern_result/luma_blink.png',
    'luma/tavern_welcome/background.png',
    'luma/tavern_welcome/env_candle.png',
    'luma/tavern_welcome/env_fire.png',
    'luma/tavern_welcome/luma_blink.png',
    'luma/tavern_welcome/luma_talk.png',
    # Journey painted tiles and the painted HUD bands.
    'journey/hud_bottom.png',
    'journey/hud_top.png',
    'journey/tiles/tile_01.png',
    'journey/tiles/tile_02.png',
    'journey/tiles/tile_04.png',
    'journey/tiles/tile_05.png',
    'journey/tiles/tile_08.png',
)

# Outputs that no screen loads. Each entry is justified in
# STAGE7_RESULT.md; the short form here keeps the pack and its manifest in
# sync. All of these are baked-English or pre-rework art that the localized,
# code-drawn UI replaced.
PRUNE_OUTPUTS = (
    # Baked-English onboarding plaques/captions/logo replaced by PixelPanel +
    # ScreenTitle + WheelPicker text.
    'ui/onboarding/button_begin_plaque.png',
    'ui/onboarding/caption_min_hours.png',
    'ui/onboarding/logo_text.png',
    'ui/onboarding/panel_rules_card.png',
    'ui/onboarding/picker_window_bedtime.png',
    'ui/onboarding/picker_window_wakeup.png',
    'ui/onboarding/selection_arrow.png',
    # Old full-page tutorial art and its baked-English buttons. LumaTutorial
    # is now one continuous tavern scene with localized labels.
    'ui/tutorial/btn_next.png',
    'ui/tutorial/btn_next_pressed.png',
    'ui/tutorial/btn_skip.png',
    'ui/tutorial/btn_skip_pressed.png',
    'ui/tutorial/step1.png',
    'ui/tutorial/step2.png',
    'ui/tutorial/step3.png',
    # Settings rows/header/version are drawn by SettingsDrawer/Plank/Toggle
    # and the ScreenTitle/version footer instead of baked sprites.
    'ui/settings/header.png',
    'ui/settings/row_change.png',
    'ui/settings/row_eink.png',
    'ui/settings/row_eink_off.png',
    'ui/settings/row_notif.png',
    'ui/settings/row_reset.png',
    'ui/settings/row_window.png',
    'ui/settings/version.png',
    # Old baked button art; PixelButton draws every tone in code.
    'ui/buttons/btn_gold.png',
    'ui/buttons/btn_gold_pressed.png',
    'ui/buttons/btn_wood_compact.png',
    'ui/buttons/btn_wood_compact_pressed.png',
    # Mosaic back button is a PixelButton; only the tiles are drawn.
    'ui/mosaic/btn_back.png',
    'ui/mosaic/btn_back_pressed.png',
    # Chest screens never render the baked-English title/plaque/ribbon/claim
    # sprites (Chest.gd comment and screens_batch_b_smoke prove it).
    'ui/chest/button_claim.png',
    'ui/chest/plaque_ready.png',
    'ui/chest/ribbon_lucky.png',
    'ui/chest/ribbon_rare.png',
    'ui/chest/title_weekly_chest.png',
    'ui/chest/title_weekly_chest_gold.png',
    'ui/chest/title_weekly_loot.png',
    # Inventory is localized; the baked title/close sprites are not drawn.
    'ui/bag/button_close.png',
    'ui/bag/title.png',
)

# `sprites/**` is intentionally absent: the hero rig is regenerated on a
# separate branch, so this pass must not delete anything there.

_SIDECAR_SUFFIXES = ('.import',)


def _read_sidecar(path):
    with open(path, encoding='utf-8') as handle:
        return handle.read()


def _set_param(text, name, value):
    """Replace ``name=...`` in an .import file, or append it."""
    lines = text.splitlines()
    prefix = name + '='
    for index, line in enumerate(lines):
        if line.startswith(prefix):
            lines[index] = prefix + value
            return '\n'.join(lines) + ('\n' if text.endswith('\n') else '')
    lines.append(prefix + value)
    return '\n'.join(lines) + '\n'


def apply_import_settings(pack_dir, quality=None):
    """Write lossy import settings for the painted allow-list.

    Returns ``(changed, missing)`` counts. Missing entries are skipped so the
    pass stays idempotent even after pruning.
    """
    quality = DEFAULT_QUALITY if quality is None else float(quality)
    if not 0.0 < quality <= 1.0:
        raise ValueError('lossy quality must be in (0, 1], got %r' % (quality,))
    quality_text = ('%g' % quality)
    changed = 0
    missing = 0
    for relative in LOSSY_PAINTED:
        sidecar = os.path.join(pack_dir, relative + '.import')
        if not os.path.isfile(sidecar):
            missing += 1
            continue
        original = _read_sidecar(sidecar)
        text = original
        text = _set_param(text, 'compress/mode', '1')
        text = _set_param(text, 'compress/lossy_quality', quality_text)
        text = _set_param(text, 'compress/high_quality', 'false')
        text = _set_param(text, 'mipmaps/generate', 'false')
        if text != original:
            with open(sidecar, 'w', encoding='utf-8') as handle:
                handle.write(text)
            changed += 1
    print('import_settings: %d lossy assets at quality %s (%d changed, %d missing)'
          % (len(LOSSY_PAINTED), quality_text, changed, missing))
    return changed, missing


def _pruned_files(pack_dir):
    """Yield the concrete files a prune entry owns (PNG + sidecars)."""
    for relative in PRUNE_OUTPUTS:
        if not relative.endswith('.png'):
            raise ValueError('prune entry must be a .png output: %r' % relative)
        stem = relative[:-len('.png')]
        candidates = (
            relative,
            relative + '.import',
            stem + '.json',
            stem + '.tres',
        )
        for candidate in candidates:
            path = os.path.join(pack_dir, candidate)
            if os.path.isfile(path):
                yield candidate, path


def _manifest_text(manifest):
    return json.dumps(manifest, indent=1, sort_keys=True) + '\n'


def _prune_manifest(manifest, removed_paths):
    """Drop manifest entries whose texture was pruned (in place)."""
    removed = 0
    for section in list(manifest):
        entries = manifest[section]
        if not isinstance(entries, dict):
            continue
        for name in list(entries):
            entry = entries[name]
            if not isinstance(entry, dict):
                continue
            texture = entry.get('texture')
            if texture in removed_paths:
                del entries[name]
                removed += 1
                continue
            zones = entry.get('zones')
            if isinstance(zones, list):
                kept = [zone for zone in zones
                        if not (isinstance(zone, dict)
                                and zone.get('texture') in removed_paths)]
                if len(kept) != len(zones):
                    entry['zones'] = kept
                    removed += len(zones) - len(kept)
    return removed


def prune_outputs(pack_dir):
    """Delete proven-unused outputs and their manifest entries."""
    removed_files = 0
    removed_paths = set()
    for relative, path in _pruned_files(pack_dir):
        os.remove(path)
        removed_files += 1
        if relative.endswith('.png'):
            removed_paths.add(relative)

    manifest_path = os.path.join(pack_dir, 'manifest.json')
    removed_entries = 0
    if os.path.isfile(manifest_path) and removed_paths:
        with open(manifest_path, encoding='utf-8') as handle:
            manifest = json.load(handle)
        removed_entries = _prune_manifest(manifest, removed_paths)
        text = _manifest_text(manifest)
        if _read_sidecar(manifest_path) != text:
            with open(manifest_path, 'w', encoding='utf-8') as handle:
                handle.write(text)

    print('prune: removed %d files, %d manifest entries (%d prune outputs)'
          % (removed_files, removed_entries, len(PRUNE_OUTPUTS)))
    return removed_files, removed_entries
