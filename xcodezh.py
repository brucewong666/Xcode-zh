#!/usr/bin/env python3
import argparse
import copy
import json
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

VERSION = "1.0.5-experimental"
AREAS = ("Frameworks", "SharedFrameworks", "PlugIns", "Applications")
PLACEHOLDER = re.compile(r"%(?:\d+\$)?[-+#0 '.]*\d*(?:\.\d+)?[@a-zA-Z]|%#@[^@]+@")
TEMPLATE_TOKEN = re.compile(r"___[^_]+(?:_[^_]+)*___|\$\([^)]*\)|%(?:\d+\$)?[@difs]")


def app_info(app: Path):
    with (app / "Contents/Info.plist").open("rb") as f:
        info = plistlib.load(f)
    return {
        "version": info.get("CFBundleShortVersionString", "?"),
        "build": info.get("ProductBuildVersion", info.get("CFBundleVersion", "?")),
        "bundleId": info.get("CFBundleIdentifier", "?"),
    }


def load_catalog(path: Path):
    data = json.loads(path.read_text(encoding="utf-8"))
    translations = data.get("translations")
    if data.get("schemaVersion") != 1 or not isinstance(translations, dict):
        raise ValueError("翻译目录格式无效")
    for source, target in translations.items():
        if not isinstance(source, str) or not isinstance(target, str):
            raise ValueError("翻译键和值必须是字符串")
        if sorted(PLACEHOLDER.findall(source)) != sorted(PLACEHOLDER.findall(target)):
            raise ValueError(f"占位符不一致：{source!r} -> {target!r}")
    scoped_text_keys = data.get("scopedTextKeys", [])
    if not isinstance(scoped_text_keys, list) or not all(
        isinstance(key, str) and key in translations for key in scoped_text_keys
    ):
        raise ValueError("作用域文本键必须引用已审校的翻译键")
    if len(scoped_text_keys) != len(set(scoped_text_keys)):
        raise ValueError("作用域文本键不能重复")
    for override in data.get("metadataOverrides", []):
        relative = _safe_relative_path(override.get("path", ""))
        if relative.suffix != ".xcplugindata" or not isinstance(override.get("id"), str):
            raise ValueError("元数据覆盖格式无效")
        fields = override.get("fields")
        if not isinstance(fields, dict) or not fields:
            raise ValueError("元数据覆盖缺少显示字段")
        for field, expected in fields.items():
            if not isinstance(field, str) or not isinstance(expected, str) or expected not in translations:
                raise ValueError("元数据覆盖必须引用已审校的翻译键")
    for resource in data.get("supplementalResources", []):
        relative = _safe_relative_path(resource.get("path", ""))
        if relative.suffix not in (".strings", ".stringsdict"):
            raise ValueError("补充资源路径格式无效")
        values = resource.get("values")
        if not isinstance(values, dict):
            raise ValueError("补充资源内容格式无效")
        if not all(isinstance(k, str) and isinstance(v, str) for k, v in values.items()):
            raise ValueError("补充资源键和值必须是字符串")
    return data, translations


def plutil_read(path: Path):
    result = subprocess.run(
        ["/usr/bin/plutil", "-convert", "json", "-o", "-", str(path)],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    if result.returncode:
        return None
    try:
        return json.loads(result.stdout)
    except Exception:
        return None


def plutil_write(path: Path, value):
    fd, temp_name = tempfile.mkstemp(suffix=".json")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(value, f, ensure_ascii=False)
        subprocess.run(
            ["/usr/bin/plutil", "-convert", "binary1", "-o", str(path), temp_name],
            check=True,
        )
    finally:
        if os.path.exists(temp_name):
            os.unlink(temp_name)


def translate_nested(value, translations):
    if isinstance(value, dict):
        changed = 0
        output = {}
        for key, item in value.items():
            output[key], count = translate_nested(item, translations)
            changed += count
        return output, changed
    if isinstance(value, list):
        changed = 0
        output = []
        for item in value:
            translated, count = translate_nested(item, translations)
            output.append(translated)
            changed += count
        return output, changed
    if isinstance(value, str) and value in translations:
        return translations[value], 1
    return value, 0


def _safe_relative_path(value):
    path = Path(value)
    if path.is_absolute() or ".." in path.parts:
        raise ValueError(f"资源路径必须位于 Xcode 副本内：{value!r}")
    return path


def _confined_target_path(root: Path, relative: Path, *, allow_hardlink=False):
    """Return a write target only when every existing path component is local.

    The catalog is trusted, but the application copy can contain links. Refuse
    links rather than allowing a managed resource write to escape the clone.
    """
    relative = _safe_relative_path(relative)
    if root.is_symlink():
        raise ValueError(f"目标应用不能是符号链接：{root}")
    resolved_root = root.resolve(strict=True)
    cursor = root
    for part in relative.parts:
        cursor = cursor / part
        if cursor.is_symlink():
            raise ValueError(f"拒绝写入符号链接路径：{cursor}")
    resolved_parent = cursor.parent.resolve(strict=False)
    if os.path.commonpath((str(resolved_root), str(resolved_parent))) != str(resolved_root):
        raise ValueError(f"资源路径超出目标应用：{relative}")
    if (
        not allow_hardlink
        and cursor.exists()
        and cursor.is_file()
        and cursor.stat().st_nlink > 1
    ):
        raise ValueError(f"拒绝覆盖硬链接资源：{cursor}")
    return cursor


def _atomic_copy2(source: Path, destination: Path):
    """Copy through a sibling temporary file, then replace the directory entry.

    Xcode ships a few resources as hard links. Replacing the destination entry
    breaks that link without ever mutating another linked path (including one
    outside the managed application clone).
    """
    fd, temp_name = tempfile.mkstemp(prefix=".xcodezh-copy-", dir=destination.parent)
    os.close(fd)
    try:
        shutil.copy2(source, temp_name)
        os.replace(temp_name, destination)
    finally:
        if os.path.exists(temp_name):
            os.unlink(temp_name)


def _find_dicts_by_id(value, identifier):
    matches = []
    if isinstance(value, dict):
        if value.get("id") == identifier:
            matches.append(value)
        for item in value.values():
            matches.extend(_find_dicts_by_id(item, identifier))
    elif isinstance(value, list):
        for item in value:
            matches.extend(_find_dicts_by_id(item, identifier))
    return matches


def _template_display_slots(root):
    for key in ("Name", "Summary", "Description"):
        if isinstance(root.get(key), str):
            yield root, key
    options = root.get("Options")
    if not isinstance(options, list):
        return
    for option in options:
        if not isinstance(option, dict):
            continue
        for key in ("Name", "Description"):
            if isinstance(option.get(key), str):
                yield option, key
        titles, values = option.get("ValueTitles"), option.get("Values")
        if not isinstance(titles, list) or not all(isinstance(v, str) for v in titles):
            continue
        if isinstance(values, list) and len(values) != len(titles):
            continue
        for index in range(len(titles)):
            yield titles, index


def _redact_template_display_fields(root):
    redacted = copy.deepcopy(root)
    for container, key in _template_display_slots(redacted):
        container[key] = "<XCODEZH-DISPLAY>"
    return redacted


def translate_template_info(root, translations):
    before = copy.deepcopy(root)
    changed = 0
    for container, key in _template_display_slots(root):
        source = container[key]
        target = translations.get(source)
        if target is None or target == source:
            continue
        if TEMPLATE_TOKEN.findall(source) != TEMPLATE_TOKEN.findall(target):
            raise ValueError(f"模板占位符不一致：{source!r} -> {target!r}")
        container[key] = target
        changed += 1
    if _redact_template_display_fields(before) != _redact_template_display_fields(root):
        raise ValueError("模板的非显示字段发生变化")
    return root, changed


def localize_template_info(source: Path, target: Path, translations):
    source_root = source / "Contents/Developer"
    if not source_root.is_dir():
        return {"restored": 0, "filesChanged": 0, "valuesChanged": 0, "skipped": 0}
    restored = files_changed = values_changed = skipped = 0
    for source_path in source_root.rglob("TemplateInfo.plist"):
        if source_path.is_symlink() or not source_path.is_file():
            skipped += 1
            continue
        relative = source_path.relative_to(source)
        target_path = _confined_target_path(target, relative)
        if not target_path.parent.is_dir():
            skipped += 1
            continue
        raw = source_path.read_bytes()
        try:
            value = plistlib.loads(raw)
        except Exception:
            value = None
        shutil.copy2(source_path, target_path)
        restored += 1
        if not isinstance(value, dict):
            skipped += 1
            continue
        translated, count = translate_template_info(value, translations)
        if not count:
            continue
        fmt = plistlib.FMT_BINARY if raw.startswith(b"bplist00") else plistlib.FMT_XML
        fd, temp_name = tempfile.mkstemp(prefix=".xcodezh-template-", dir=target_path.parent)
        os.close(fd)
        try:
            shutil.copy2(source_path, temp_name)
            with open(temp_name, "wb") as f:
                plistlib.dump(translated, f, fmt=fmt, sort_keys=False)
            os.replace(temp_name, target_path)
        finally:
            if os.path.exists(temp_name):
                os.unlink(temp_name)
        files_changed += 1
        values_changed += count
    return {
        "restored": restored,
        "filesChanged": files_changed,
        "valuesChanged": values_changed,
        "skipped": skipped,
    }


def apply_metadata_overrides(source: Path, target: Path, catalog, translations):
    """Patch only reviewed display fields in plug-in metadata.

    Command and settings identifiers remain untouched. Every configured field
    includes its expected English value, so an Xcode schema/content change is
    skipped instead of being guessed at.
    """
    grouped = {}
    for override in catalog.get("metadataOverrides", []):
        relative = _safe_relative_path(override["path"])
        grouped.setdefault(relative, []).append(override)

    files_changed = values_changed = skipped = 0
    for relative, overrides in grouped.items():
        source_path = source / relative
        target_path = _confined_target_path(target, relative)
        if not source_path.is_file() or not target_path.parent.is_dir():
            skipped += len(overrides)
            continue

        # Always rebuild a managed metadata file from the matching original.
        shutil.copy2(source_path, target_path)
        value = plutil_read(target_path)
        if not isinstance(value, dict):
            skipped += len(overrides)
            continue

        file_changed = False
        for override in overrides:
            matches = _find_dicts_by_id(value, override["id"])
            if len(matches) != 1:
                skipped += 1
                continue
            record = matches[0]
            override_changed = False
            for field, expected in override.get("fields", {}).items():
                translated = translations.get(expected)
                if record.get(field) != expected or translated is None:
                    skipped += 1
                    continue
                if translated != expected:
                    record[field] = translated
                    values_changed += 1
                    override_changed = True
            file_changed = file_changed or override_changed
        if file_changed:
            plutil_write(target_path, value)
            files_changed += 1
    return {
        "filesChanged": files_changed,
        "valuesChanged": values_changed,
        "skipped": skipped,
    }


def _english_resource_baseline(path: Path):
    locale_dir = path.parent
    parent = locale_dir.parent
    for locale_name in ("en.lproj", "English.lproj"):
        candidate = parent / locale_name / path.name
        values = plutil_read(candidate) if candidate.exists() else None
        if isinstance(values, dict):
            return values
    return {}


def apply_supplemental_resources(target: Path, catalog, previous_managed=None):
    """Add reviewed keys missing from Apple's English resource tables."""
    previous_managed = previous_managed if isinstance(previous_managed, dict) else {}
    files_changed = values_changed = skipped = 0
    locale_dirs = set()
    configured = {}
    for resource in catalog.get("supplementalResources", []):
        relative = str(_safe_relative_path(resource["path"]))
        configured[relative] = resource.get("values", {})

    managed = {relative: sorted(values) for relative, values in configured.items()}
    for relative_string in sorted(set(previous_managed) | set(configured)):
        relative = _safe_relative_path(relative_string)
        if relative.suffix not in (".strings", ".stringsdict"):
            skipped += 1
            continue
        path = _confined_target_path(target, relative)
        values = plutil_read(path) if path.exists() else {}
        if not isinstance(values, dict):
            skipped += 1
            continue
        original = dict(values)
        baseline = _english_resource_baseline(path)
        for key in previous_managed.get(relative_string, []):
            if key in baseline:
                values[key] = baseline[key]
            else:
                values.pop(key, None)
        for key, translated in configured.get(relative_string, {}).items():
            if not isinstance(key, str) or not isinstance(translated, str):
                skipped += 1
                continue
            values[key] = translated
        changed = sum(1 for key in set(original) | set(values) if original.get(key) != values.get(key))
        if changed or (not path.exists() and relative_string in configured):
            path.parent.mkdir(parents=True, exist_ok=True)
            plutil_write(path, values)
            files_changed += 1
            values_changed += changed
        if relative_string in configured:
            locale_dirs.add(str(path.parent.relative_to(target)))
    return {
        "filesChanged": files_changed,
        "valuesChanged": values_changed,
        "skipped": skipped,
        "localeDirs": sorted(locale_dirs),
        "managed": managed,
    }


def restore_xcspec(source: Path, target: Path):
    restored = 0
    for area in AREAS:
        source_area = source / "Contents" / area
        if not source_area.exists():
            continue
        for item in source_area.rglob("*.xcspec"):
            if item.is_symlink() or not item.is_file():
                continue
            relative = item.relative_to(source)
            destination = _confined_target_path(
                target, relative, allow_hardlink=True
            )
            if destination.exists():
                # Preserve Apple's internal hard-link topology when the clean
                # source and clone already contain identical bytes.
                if destination.is_file() and destination.read_bytes() == item.read_bytes():
                    continue
                _atomic_copy2(item, destination)
                restored += 1
    return restored


def safe_localize(source: Path, target: Path, catalog_path: Path):
    source_info, target_info = app_info(source), app_info(target)
    if source_info["build"] != target_info["build"]:
        raise RuntimeError(
            f"Build 不一致：原版 {source_info['build']}，副本 {target_info['build']}"
        )
    catalog, translations = load_catalog(catalog_path)
    resources = target / "Contents/Resources"
    marker_path = _confined_target_path(
        target, Path("Contents/Resources/.xcodezh-managed")
    )
    previous_marker = {}
    if marker_path.exists():
        try:
            previous_marker = json.loads(marker_path.read_text(encoding="utf-8"))
        except Exception:
            previous_marker = {}
    restored = restore_xcspec(source, target)
    metadata = apply_metadata_overrides(source, target, catalog, translations)
    templates = localize_template_info(source, target, translations)
    locale_dirs = files_changed = values_changed = skipped = 0
    generated = []
    for area in AREAS:
        base = target / "Contents" / area
        if not base.exists():
            continue
        locales = [
            p for p in base.rglob("*.lproj")
            if p.name in ("en.lproj", "English.lproj") and not p.is_symlink()
        ]
        for source_locale in locales:
            destination_relative = (source_locale.parent / "zh-Hans.lproj").relative_to(target)
            destination = _confined_target_path(target, destination_relative)
            shutil.copytree(source_locale, destination, symlinks=True, dirs_exist_ok=True)
            locale_dirs += 1
            generated.append(str(destination.relative_to(target)))
            for resource in destination.rglob("*"):
                if not resource.is_file() or resource.suffix not in (".strings", ".stringsdict"):
                    continue
                resource = _confined_target_path(target, resource.relative_to(target))
                values = plutil_read(resource)
                if not isinstance(values, dict):
                    skipped += 1
                    continue
                translated, count = translate_nested(values, translations)
                if count:
                    plutil_write(resource, translated)
                    files_changed += 1
                    values_changed += count
    main_locale = _confined_target_path(
        target, Path("Contents/Resources/zh-Hans.lproj")
    )
    main_locale.mkdir(parents=True, exist_ok=True)
    generated.append(str(main_locale.relative_to(target)))
    info_path = _confined_target_path(target, Path("Contents/Info.plist"))
    with info_path.open("rb") as f:
        info = plistlib.load(f)
    info.pop("CFBundleLocalizations", None)
    info["CFBundleAllowMixedLocalizations"] = True
    with info_path.open("wb") as f:
        plistlib.dump(info, f, fmt=plistlib.FMT_BINARY, sort_keys=False)
    supplemental = apply_supplemental_resources(
        target, catalog, previous_marker.get("supplementalManaged")
    )
    generated.extend(supplemental["localeDirs"])
    marker = {
        "toolVersion": VERSION,
        "mode": "safe",
        "sourcePath": str(source),
        "sourceBuild": source_info["build"],
        "targetBuild": target_info["build"],
        "catalogSchema": catalog["schemaVersion"],
        "localeDirs": locale_dirs,
        "translatedFiles": files_changed,
        "translatedValues": values_changed,
        "skippedResources": skipped,
        "restoredXcspecFiles": restored,
        "metadataFilesChanged": metadata["filesChanged"],
        "metadataValuesChanged": metadata["valuesChanged"],
        "metadataOverridesSkipped": metadata["skipped"],
        "restoredTemplateInfoFiles": templates["restored"],
        "translatedTemplateInfoFiles": templates["filesChanged"],
        "translatedTemplateInfoValues": templates["valuesChanged"],
        "skippedTemplateInfoFiles": templates["skipped"],
        "supplementalFilesChanged": supplemental["filesChanged"],
        "supplementalValuesChanged": supplemental["valuesChanged"],
        "supplementalResourcesSkipped": supplemental["skipped"],
        "supplementalManaged": supplemental["managed"],
        "generatedLocales": sorted(set(generated)),
    }
    marker_path.write_text(
        json.dumps(marker, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    return marker


def scan(app: Path, catalog_path: Path):
    _, translations = load_catalog(catalog_path)
    report = {
        "app": str(app), "info": app_info(app), "localeDirs": 0,
        "stringsFiles": 0, "parseableFiles": 0, "values": 0,
        "catalogMatches": 0, "nullCanaryFiles": 0, "compiledNibs": 0,
    }
    for area in AREAS:
        base = app / "Contents" / area
        if not base.exists():
            continue
        report["localeDirs"] += sum(1 for _ in base.rglob("*.lproj"))
        report["compiledNibs"] += sum(1 for _ in base.rglob("*.nib"))
        for path in list(base.rglob("*.strings")) + list(base.rglob("*.stringsdict")):
            report["stringsFiles"] += 1
            if path.read_bytes()[:10] == b"NULLcanary":
                report["nullCanaryFiles"] += 1
                continue
            values = plutil_read(path)
            if not isinstance(values, dict):
                continue
            report["parseableFiles"] += 1
            stack = [values]
            while stack:
                item = stack.pop()
                if isinstance(item, dict): stack.extend(item.values())
                elif isinstance(item, list): stack.extend(item)
                elif isinstance(item, str):
                    report["values"] += 1
                    report["catalogMatches"] += int(item in translations)
    return report


def merge_entitlements(input_path: Path, output_path: Path):
    try:
        with input_path.open("rb") as f:
            entitlements = plistlib.load(f)
    except Exception:
        entitlements = {}
    entitlements["com.apple.security.cs.allow-dyld-environment-variables"] = True
    entitlements["com.apple.security.cs.disable-library-validation"] = True
    with output_path.open("wb") as f:
        plistlib.dump(entitlements, f, fmt=plistlib.FMT_XML, sort_keys=True)
    return {"entitlements": sorted(entitlements)}


def set_mode(target: Path, mode: str):
    marker_path = target / "Contents/Resources/.xcodezh-managed"
    if not marker_path.exists():
        raise RuntimeError("缺少管理标记")
    marker = json.loads(marker_path.read_text(encoding="utf-8"))
    marker["toolVersion"] = VERSION
    marker["mode"] = mode
    marker_path.write_text(json.dumps(marker, ensure_ascii=False, indent=2), encoding="utf-8")
    return marker


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("info", "safe", "scan", "restore-xcspec", "validate", "merge-entitlements", "set-mode"))
    parser.add_argument("--source", type=Path)
    parser.add_argument("--target", type=Path)
    parser.add_argument("--catalog", type=Path, required=False)
    parser.add_argument("--input", type=Path, required=False)
    parser.add_argument("--output", type=Path, required=False)
    parser.add_argument("--mode", choices=("safe", "experimental"), required=False)
    args = parser.parse_args()
    if args.action == "validate":
        catalog, translations = load_catalog(args.catalog)
        result = {"schemaVersion": catalog["schemaVersion"], "translations": len(translations)}
    elif args.action == "set-mode":
        result = set_mode(args.target, args.mode)
    elif args.action == "merge-entitlements":
        result = merge_entitlements(args.input, args.output)
    elif args.action == "info":
        result = app_info(args.target)
    elif args.action == "safe":
        result = safe_localize(args.source, args.target, args.catalog)
    elif args.action == "scan":
        result = scan(args.target, args.catalog)
    else:
        result = {"restoredXcspecFiles": restore_xcspec(args.source, args.target)}
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
