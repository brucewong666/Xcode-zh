import copy
import importlib.util
import json
import os
import plistlib
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("xcodezh", ROOT / "xcodezh.py")
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class XcodeZHTests(unittest.TestCase):
    def test_catalog_and_placeholders(self):
        catalog, translations = MODULE.load_catalog(ROOT / "translations.json")
        self.assertEqual(catalog["schemaVersion"], 1)
        self.assertGreaterEqual(len(translations), 1400)
        self.assertEqual(translations["File"], "文件")
        self.assertEqual(translations["Clone…"], "克隆…")
        self.assertEqual(translations["New Project"], "新建项目")
        self.assertEqual(translations["Coding Intelligence"], "编码智能")
        self.assertGreaterEqual(len(catalog["metadataOverrides"]), 7)
        self.assertGreaterEqual(len(catalog["supplementalResources"]), 5)
        self.assertGreaterEqual(len(catalog["scopedTextKeys"]), 20)
        self.assertIn("Package Dependencies", catalog["scopedTextKeys"])
        self.assertIn("Coding Intelligence", catalog["scopedAttributedSubstringKeys"])
        self.assertEqual(translations["No Debug Session"], "没有调试会话")
        self.assertEqual(translations["Show All Run Destinations"], "显示所有运行目标")

    def test_metadata_override_is_identifier_and_field_scoped(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            relative = Path("Contents/Test.framework/Resources/Test.xcplugindata")
            source, target = root / "source.app", root / "target.app"
            source_path, target_path = source / relative, target / relative
            source_path.parent.mkdir(parents=True)
            target_path.parent.mkdir(parents=True)
            value = {
                "plug-in": {"extensions": {
                    "wanted": {"id": "example.wanted", "title": "Open…", "name": "Keep"},
                    "other": {"id": "example.other", "title": "Open…"},
                }}
            }
            with source_path.open("wb") as f:
                plistlib.dump(value, f, fmt=plistlib.FMT_BINARY)
            target_path.write_bytes(b"old")
            catalog = {"metadataOverrides": [{
                "path": str(relative), "id": "example.wanted", "fields": {"title": "Open…"}
            }]}
            result = MODULE.apply_metadata_overrides(
                source, target, catalog, {"Open…": "打开…"}
            )
            with target_path.open("rb") as f:
                changed = plistlib.load(f)
            self.assertEqual(result["valuesChanged"], 1)
            self.assertEqual(changed["plug-in"]["extensions"]["wanted"]["title"], "打开…")
            self.assertEqual(changed["plug-in"]["extensions"]["wanted"]["name"], "Keep")
            self.assertEqual(changed["plug-in"]["extensions"]["other"]["title"], "Open…")

    def test_supplemental_resource_adds_only_configured_values(self):
        with tempfile.TemporaryDirectory() as temp:
            target = Path(temp) / "Xcode-ZH.app"
            target.mkdir()
            relative = Path("Contents/Test.framework/Resources/zh-Hans.lproj/Localizable.strings")
            catalog = {"supplementalResources": [{
                "path": str(relative),
                "values": {"No Recent Projects": "没有最近使用的项目"},
            }]}
            result = MODULE.apply_supplemental_resources(target, catalog)
            with (target / relative).open("rb") as f:
                values = plistlib.load(f)
            self.assertEqual(result["valuesChanged"], 1)
            self.assertEqual(values["No Recent Projects"], "没有最近使用的项目")

    def test_supplemental_resource_rejects_parent_symlink_escape(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            target = root / "Xcode-ZH.app"
            outside = root / "outside"
            target.mkdir()
            outside.mkdir()
            os.symlink(outside, target / "Contents")
            catalog = {"supplementalResources": [{
                "path": "Contents/Resources/zh-Hans.lproj/Localizable.strings",
                "values": {"No Recent Projects": "没有最近使用的项目"},
            }]}
            with self.assertRaisesRegex(ValueError, "符号链接"):
                MODULE.apply_supplemental_resources(target, catalog)
            self.assertFalse((outside / "Resources/zh-Hans.lproj/Localizable.strings").exists())

    def test_removed_supplemental_key_restores_english_baseline(self):
        with tempfile.TemporaryDirectory() as temp:
            target = Path(temp) / "Xcode-ZH.app"
            relative = Path("Contents/Test.framework/Resources/zh-Hans.lproj/Localizable.strings")
            english = target / "Contents/Test.framework/Resources/en.lproj/Localizable.strings"
            chinese = target / relative
            english.parent.mkdir(parents=True)
            chinese.parent.mkdir(parents=True)
            with english.open("wb") as f:
                plistlib.dump({"Known": "English", "Keep": "Keep"}, f)
            with chinese.open("wb") as f:
                plistlib.dump({"Known": "中文", "Keep": "Keep", "Extra": "旧值"}, f)
            previous = {str(relative): ["Known", "Extra"]}
            result = MODULE.apply_supplemental_resources(target, {}, previous)
            with chinese.open("rb") as f:
                values = plistlib.load(f)
            self.assertEqual(values, {"Known": "English", "Keep": "Keep"})
            self.assertEqual(result["managed"], {})

    def test_metadata_override_rejects_hardlink_target(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            relative = Path("Contents/Test.xcplugindata")
            source, target = root / "source.app", root / "target.app"
            source_path = source / relative
            source_path.parent.mkdir(parents=True)
            target_path = target / relative
            target_path.parent.mkdir(parents=True)
            value = {"record": {"id": "example", "title": "Open…"}}
            with source_path.open("wb") as f:
                plistlib.dump(value, f)
            outside = root / "outside.plist"
            outside.write_bytes(source_path.read_bytes())
            os.link(outside, target_path)
            catalog = {"metadataOverrides": [{
                "path": str(relative), "id": "example", "fields": {"title": "Open…"}
            }]}
            with self.assertRaisesRegex(ValueError, "硬链接"):
                MODULE.apply_metadata_overrides(
                    source, target, catalog, {"Open…": "打开…"}
                )

    def test_xcspec_restore_atomically_breaks_hardlink(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source, target = root / "source.app", root / "target.app"
            relative = Path("Contents/Frameworks/Test.framework/Resources/Test.xcspec")
            source_path, target_path = source / relative, target / relative
            source_path.parent.mkdir(parents=True)
            target_path.parent.mkdir(parents=True)
            source_path.write_text("original", encoding="utf-8")
            outside = root / "outside.xcspec"
            outside.write_text("outside", encoding="utf-8")
            os.link(outside, target_path)
            self.assertGreater(target_path.stat().st_nlink, 1)

            self.assertEqual(MODULE.restore_xcspec(source, target), 1)
            self.assertEqual(target_path.read_text(encoding="utf-8"), "original")
            self.assertEqual(outside.read_text(encoding="utf-8"), "outside")
            self.assertEqual(target_path.stat().st_nlink, 1)

    def test_xcspec_restore_preserves_identical_hardlinks(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source, target = root / "source.app", root / "target.app"
            relative = Path("Contents/Frameworks/Test.framework/Resources/Test.xcspec")
            source_path, target_path = source / relative, target / relative
            source_path.parent.mkdir(parents=True)
            target_path.parent.mkdir(parents=True)
            source_path.write_text("identical", encoding="utf-8")
            target_path.write_text("identical", encoding="utf-8")
            sibling_one = target_path.with_suffix(".alias-one")
            sibling_two = target_path.with_suffix(".alias-two")
            os.link(target_path, sibling_one)
            os.link(target_path, sibling_two)
            self.assertEqual(target_path.stat().st_nlink, 3)

            self.assertEqual(MODULE.restore_xcspec(source, target), 0)
            self.assertEqual(target_path.stat().st_nlink, 3)
            self.assertEqual(sibling_one.read_text(encoding="utf-8"), "identical")
            self.assertEqual(sibling_two.read_text(encoding="utf-8"), "identical")

    def test_template_info_changes_only_display_allowlist(self):
        before = {
            "Identifier": "com.apple.dt.test",
            "Description": "A template.",
            "Definitions": {"main.swift": "print(\"Product Name:\")"},
            "Options": [{
                "Identifier": "storageType",
                "Name": "Storage:",
                "Description": "Storage mechanism.",
                "Default": "None",
                "Values": ["None", "Core Data"],
                "ValueTitles": ["None", "Core Data"],
                "Units": {"Core Data": {"Nodes": ["Model.xcdatamodeld"]}},
            }],
        }
        translated, count = MODULE.translate_template_info(copy.deepcopy(before), {
            "A template.": "一个模板。",
            "Storage:": "存储：",
            "Storage mechanism.": "存储机制。",
            "None": "无",
            "Core Data": "Core Data",
            "com.apple.dt.test": "禁止触碰",
            "print(\"Product Name:\")": "禁止触碰",
        })
        self.assertEqual(count, 4)
        self.assertEqual(translated["Identifier"], before["Identifier"])
        self.assertEqual(translated["Definitions"], before["Definitions"])
        self.assertEqual(translated["Options"][0]["Default"], "None")
        self.assertEqual(translated["Options"][0]["Values"], ["None", "Core Data"])
        self.assertEqual(translated["Options"][0]["Name"], "存储：")
        self.assertEqual(translated["Options"][0]["ValueTitles"], ["无", "Core Data"])

    def test_template_info_second_run_restores_source_baseline(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source, target = root / "source.app", root / "target.app"
            relative = Path("Contents/Developer/Templates/Test/TemplateInfo.plist")
            source_path, target_path = source / relative, target / relative
            source_path.parent.mkdir(parents=True)
            target_path.parent.mkdir(parents=True)
            value = {
                "Identifier": "com.apple.dt.test",
                "Name": "App",
                "Options": [{
                    "Identifier": "storageType",
                    "Name": "Storage:",
                    "Default": "None",
                    "Values": ["None"],
                    "ValueTitles": ["None"],
                }],
            }
            with source_path.open("wb") as f:
                plistlib.dump(value, f, fmt=plistlib.FMT_BINARY)
            target_path.write_bytes(b"old")

            first = MODULE.localize_template_info(
                source, target, {"App": "应用", "Storage:": "存储：", "None": "无"}
            )
            self.assertEqual(first["filesChanged"], 1)
            self.assertNotEqual(target_path.read_bytes(), source_path.read_bytes())

            second = MODULE.localize_template_info(source, target, {})
            self.assertEqual(second["filesChanged"], 0)
            self.assertEqual(target_path.read_bytes(), source_path.read_bytes())

    def test_restore_xcspec_only(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / "source.app"
            target = root / "target.app"
            relative = Path("Contents/Frameworks/Test.framework/Resources/Test.xcspec")
            (source / relative).parent.mkdir(parents=True)
            (target / relative).parent.mkdir(parents=True)
            (source / relative).write_text("original", encoding="utf-8")
            (target / relative).write_text("modified", encoding="utf-8")
            restored = MODULE.restore_xcspec(source, target)
            self.assertEqual(restored, 1)
            self.assertEqual((target / relative).read_text(encoding="utf-8"), "original")

    def test_set_mode_requires_marker(self):
        with tempfile.TemporaryDirectory() as temp:
            target = Path(temp) / "Xcode-ZH.app"
            marker = target / "Contents/Resources/.xcodezh-managed"
            marker.parent.mkdir(parents=True)
            marker.write_text(json.dumps({"mode": "safe"}), encoding="utf-8")
            result = MODULE.set_mode(target, "experimental")
            self.assertEqual(result["mode"], "experimental")
            self.assertEqual(result["toolVersion"], MODULE.VERSION)


if __name__ == "__main__":
    unittest.main()
