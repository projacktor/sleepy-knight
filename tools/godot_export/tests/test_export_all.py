import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO_ROOT / 'tools'))

from godot_export import export_generic, import_rules
import manifest_lib


SCRATCH_ROOT = Path.home() / '.cache' / 'opencode-scratch' / 'exporter-grooming'
GENERIC_SECTIONS = {'sprites', 'sprites_1bit', 'icons', 'atmosphere', 'ui'}


def _run(repo, *args, check=True):
    return subprocess.run(
        args, cwd=repo, check=check, capture_output=True, text=True,
    )


def _snapshot_pack(pack):
    snapshot = {}
    for root, _dirs, files in os.walk(pack):
        for name in files:
            path = Path(root) / name
            relative = path.relative_to(pack).as_posix()
            snapshot[relative] = (
                hashlib.sha256(path.read_bytes()).digest(),
                path.stat().st_mtime_ns,
            )
    return snapshot


class ExportAllTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        SCRATCH_ROOT.mkdir(parents=True, exist_ok=True)
        cls.tempdir = tempfile.TemporaryDirectory(
            prefix='clone-', dir=SCRATCH_ROOT,
        )
        cls.repo = Path(cls.tempdir.name) / 'repo'
        _run(
            REPO_ROOT, 'git', 'clone', '--quiet', '--local',
            str(REPO_ROOT), str(cls.repo),
        )

    @classmethod
    def tearDownClass(cls):
        cls.tempdir.cleanup()

    def setUp(self):
        _run(self.repo, 'git', 'checkout', '--', '.')
        _run(self.repo, 'git', 'clean', '-fdq')
        shutil.rmtree(self.repo / 'docs' / 'start_screen', ignore_errors=True)
        shutil.rmtree(self.repo / 'экран_утро_сон', ignore_errors=True)
        shutil.copytree(
            REPO_ROOT / 'tools',
            self.repo / 'tools',
            dirs_exist_ok=True,
            ignore=shutil.ignore_patterns('__pycache__'),
        )

    def pack(self):
        return self.repo / 'godot_assets'

    def run_export(self, *args):
        return _run(
            self.repo, 'python3', 'tools/godot_export/export_all.py',
            *args, check=False,
        )

    def leftovers(self):
        return [
            name for name in os.listdir(self.repo)
            if name.startswith('.godot_assets') or name == 'godot_assets.previous'
        ]

    def add_synthetic_raw_sources(self):
        start_screen = self.repo / 'docs' / 'start_screen'
        start_screen.mkdir(parents=True)
        with Image.open(self.repo / 'assets/start_screen/book_frame_1.png') as image:
            frame = image.convert('RGB')
        for index in range(1, 5):
            frame.save(start_screen / f'book_{index}.png')
        for name in ('sleep', 'mosaic', 'bag', 'settings'):
            shutil.copy(
                self.repo / f'assets/start_screen/{name}_pressed.png',
                start_screen / f'{name}_pressed.png',
            )

        morning = self.repo / 'экран_утро_сон'
        for subdir in ('моргание', 'разговор', 'окружение'):
            (morning / subdir).mkdir(parents=True)
        sources = (
            ('morning_base', 'кадр_1_базовый.png'),
            ('morning_blink', 'моргание/люма_моргание.png'),
            ('morning_talk_half', 'разговор/рот_приоткрыт.png'),
            ('morning_talk_open', 'разговор/рот_открыт.png'),
            ('morning_env2', 'окружение/кадр_2.png'),
            ('morning_env3', 'окружение/кадр_3.png'),
        )
        for source, target in sources:
            with Image.open(self.repo / f'assets/luma/{source}.png') as image:
                image.convert('RGB').resize(
                    (2160, 3840), Image.Resampling.NEAREST,
                ).save(morning / target)

    def test_full_rebuild_without_raw_sources_is_transactional(self):
        before = _snapshot_pack(self.pack())

        result = self.run_export()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn('FileNotFoundError', result.stderr)
        self.assertEqual(_snapshot_pack(self.pack()), before)
        self.assertEqual(self.leftovers(), [])

    def test_full_rebuild_reuses_bytes_and_carries_only_surviving_sidecars(self):
        before = _snapshot_pack(self.pack())
        # A rebuild must reproduce every surviving generic output; entries on
        # the exporter prune list are deliberately deleted after generation.
        generic_pngs = {
            path: state for path, state in before.items()
            if path.endswith('.png') and path.split('/', 1)[0] in GENERIC_SECTIONS
            and path not in import_rules.PRUNE_OUTPUTS
        }
        keep = self.pack() / 'sprites/heroes/hero_knight.png.import'
        keep.write_text('fake-sidecar', encoding='utf-8')
        orphan = self.pack() / 'icons/removed_long_ago.png.import'
        orphan.write_text('orphan', encoding='utf-8')
        self.add_synthetic_raw_sources()

        result = self.run_export()

        self.assertEqual(result.returncode, 0, result.stderr[-2000:])
        self.assertIn('swapped in the rebuilt pack', result.stdout)
        self.assertEqual(keep.read_text(encoding='utf-8'), 'fake-sidecar')
        self.assertFalse(orphan.exists())
        after = _snapshot_pack(self.pack())
        for path, state in generic_pngs.items():
            with self.subTest(path=path):
                self.assertEqual(after[path], state)
        manifest = json.loads((self.pack() / 'manifest.json').read_text(encoding='utf-8'))
        self.assertIn('hero_knight_walk', manifest['sprites'])
        self.assertTrue((self.pack() / 'start_screen/background.png').is_file())
        self.assertTrue((self.pack() / 'luma/morning/background.png').is_file())
        # The prune pass runs even on a fresh full rebuild.
        self.assertFalse((self.pack() / 'ui/tutorial/step1.png').exists())
        self.assertNotIn('step1', manifest['ui'])
        self.assertEqual(self.leftovers(), [])

    def test_only_generic_preserves_other_manifest_sections_and_is_quiet(self):
        original_manifest = json.loads(
            (self.pack() / 'manifest.json').read_text(encoding='utf-8'),
        )

        first = self.run_export('--only', 'generic')

        self.assertEqual(first.returncode, 0, first.stderr[-2000:])
        updated_manifest = json.loads(
            (self.pack() / 'manifest.json').read_text(encoding='utf-8'),
        )
        self.assertEqual(set(updated_manifest), set(original_manifest))
        for section in set(original_manifest) - GENERIC_SECTIONS:
            with self.subTest(section=section):
                self.assertEqual(updated_manifest[section], original_manifest[section])
        first_snapshot = _snapshot_pack(self.pack())
        first_status = _run(
            self.repo, 'git', 'status', '--short', '--untracked-files=all',
        ).stdout

        second = self.run_export('--only', 'generic')

        self.assertEqual(second.returncode, 0, second.stderr[-2000:])
        self.assertEqual(_snapshot_pack(self.pack()), first_snapshot)
        self.assertEqual(
            _run(self.repo, 'git', 'status', '--short', '--untracked-files=all').stdout,
            first_status,
        )
        self.assertEqual(self.leftovers(), [])

    def test_standalone_journey_keeps_the_rest_of_the_pack(self):
        manifest = self.pack() / 'manifest.json'
        before = json.loads(manifest.read_text(encoding='utf-8'))
        _run(self.repo, 'python3', 'tools/godot_export/export_journey.py')
        after = json.loads(manifest.read_text(encoding='utf-8'))
        self.assertEqual({k: v for k, v in before.items() if k != 'journey'},
                         {k: v for k, v in after.items() if k != 'journey'})
        self.assertEqual(set(after['journey']), set(before['journey']))

    def test_only_rejects_unknown_and_empty_modules(self):
        for module in ('bogus', ''):
            with self.subTest(module=module):
                result = self.run_export('--only', module)
                self.assertEqual(result.returncode, 2)

    def test_manifest_fps_overrides_name_default(self):
        data = {
            'sprites': {
                'hero_knight_walk': {
                    'path': 'sprites/heroes/hero_knight_walk.png',
                    'frames': 6,
                    'fps': 3.25,
                },
                'hero_druid_walk': {
                    'path': 'sprites/heroes/hero_druid_walk.png',
                    'frames': 6,
                },
            },
        }
        with mock.patch.object(export_generic, '_export_strip_entry') as export:
            export_generic.export_sprites(data, 'sprites', 'sprites')

        fps_by_name = {
            call.args[2]: call.args[4] for call in export.call_args_list
        }
        self.assertEqual(fps_by_name, {
            'hero_knight_walk': 3.25,
            'hero_druid_walk': export_generic.WALK_FPS,
        })


class ManifestLibraryTests(unittest.TestCase):
    def test_update_writes_only_the_json_manifest(self):
        with tempfile.TemporaryDirectory() as tempdir:
            data_path = Path(tempdir) / 'manifest.data.json'
            with mock.patch.object(manifest_lib, 'DATA_PATH', str(data_path)):
                manifest_lib.update('sprites', 'example', {'frames': 1})

            manifest = json.loads(data_path.read_text(encoding='utf-8'))
            self.assertEqual(manifest['sprites'], {'example': {'frames': 1}})
            self.assertFalse((Path(tempdir) / 'manifest.ts').exists())


if __name__ == '__main__':
    unittest.main()
