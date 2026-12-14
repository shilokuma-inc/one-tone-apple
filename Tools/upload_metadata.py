#!/usr/bin/env python3
"""App Store のアプリ名・サブタイトル・説明文・キーワード・プロモーションテキスト・URL・新機能・審査メモを App Store Connect に反映する。

`AppStore/metadata/<言語>.json` と `AppStore/metadata/shared.json` を読み、
対象バージョンの言語ごとに書き込む。`AppStore/metadata/review_notes.txt` があれば、
App Review Information の Notes（審査メモ）にも書き込む。審査メモは言語ごとではなく
バージョンごとに 1 つなので、言語によらず同じ内容になる。

「このバージョンの新機能」（whatsNew）はバージョンごとに違う文なので、言語ごとの JSON には持たず
`AppStore/metadata/whats_new/<バージョン>.json` に置く。反映先のバージョン名と一致するファイルだけを書き込み、
無ければ App Store Connect 側の値をそのまま残す（前の版の文が次の版に載らないようにするため）。

`<言語>.json` の `name` は、その言語のアプリ名（App 情報。iOS / macOS で共通）に書き込む。
App Store のアプリ名は言語ごとに重複を判定され、言語を追加すると主言語の名前が使われるので、
その名前を別のアプリが使っている言語は `name` で別の名前を指定してから追加する。
`subtitle`（サブタイトル）も App 情報の言語ごとの項目なので、アプリ名と同じく App 情報に書き込む。

    python3 Tools/upload_metadata.py            # 反映する
    python3 Tools/upload_metadata.py --dry-run  # 現在値との差分だけ出す
    python3 Tools/upload_metadata.py --check    # App Store Connect につながず、手元のファイルだけ検査する
    python3 Tools/upload_metadata.py --export   # App Store Connect の現在値を AppStore/metadata の JSON に書き出す

このアプリは iOS と macOS を同じ Bundle ID で配信しているが、App Store Connect のバージョン
（と説明文）は platform ごとに別物。`--platform ios` / `--platform macos` / `--platform both`（既定）で
反映先を選ぶ。both のときは両方のバージョンに同じ内容を書き込む。

認証は App Store Connect API Key（.p8）。次の環境変数でも渡せる。

    APP_STORE_CONNECT_KEY_ID / APP_STORE_CONNECT_ISSUER_ID / APP_STORE_CONNECT_PRIVATE_KEY_PATH

触るのは **編集できる状態のバージョンだけ**。審査中や配信済みのバージョンは対象にしない。
JSON に書いていない任意の項目（例: 省略した name）は App Store Connect 側の値をそのまま残す。
promotionalText と marketingUrl は入れ忘れても App Store Connect 側で気づきにくいので必須にしている。

PyJWT が要る（--check では不要）: `python3 -m pip install pyjwt cryptography`
"""

from __future__ import annotations

import argparse
import difflib
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from app_store_config import ROOT, Language, bundle_id, languages, parse_list, platforms

METADATA_DIR = ROOT / "AppStore" / "metadata"

#: 言語によらない値をまとめたファイル
SHARED_FILE = "shared.json"

#: App Store Connect 側の上限。超えると反映時に弾かれるので、手元で先に落とす。
LIMITS = {
    "name": 30,
    "subtitle": 30,
    "description": 4000,
    "keywords": 100,
    "promotionalText": 170,
}

#: アプリ名の項目。説明文などと違い、バージョンではなく App 情報（appInfoLocalizations）に書き込む
APP_NAME_FIELD = "name"

#: サブタイトルの項目。アプリ名と同じく App 情報（appInfoLocalizations）に書き込む。省略した言語は App Store Connect 側の値を残す
SUBTITLE_FIELD = "subtitle"

#: プライバシーポリシー URL の項目。App 情報の言語ごとの項目で、全言語で同じ値（shared.json）を書き込む。
#: 審査に出すときに全言語で必須（空の言語があると提出できない）
PRIVACY_POLICY_FIELD = "privacyPolicyUrl"

#: App 情報（iOS / macOS で共通）に書き込む項目。説明文の言語（appStoreVersionLocalizations）には送らない
APP_INFO_FIELDS = (APP_NAME_FIELD, SUBTITLE_FIELD, PRIVACY_POLICY_FIELD)

#: App Review Information の Notes に書く内容。言語によらず 1 つ。無ければ App Store Connect 側の値をそのまま残す
REVIEW_NOTES_FILE = "review_notes.txt"

#: Notes の上限（App Store Connect の画面と同じ）
REVIEW_NOTES_LIMIT = 4000

#: 「このバージョンの新機能」を置くディレクトリ。`<バージョン>.json` に言語ごとの文を書く
WHATS_NEW_DIR = "whats_new"

#: whatsNew の上限（App Store Connect の画面と同じ）
WHATS_NEW_LIMIT = 4000

#: `--export` が書き出すファイルに付けるコメント（既にファイルがあればそちらの _comment を残す）
SHARED_COMMENT = [
    "言語によらず同じ値を使う App Store のメタデータ。iOS / macOS の両バージョンに同じ値を書き込む。",
    "supportUrl は Apple の審査で実際に開かれるので、必ず到達できる URL にすること。",
    "marketingUrl も必須。無いと --check（PR の検査）で落ちる。",
]
LANGUAGE_COMMENT = [
    "App Store の説明文など。上限: description 4000 字 / keywords 合計 100 字（カンマ込み）/ promotionalText 170 字。",
    "promotionalText は必須（説明文の上に出る短い文。審査なしで差し替えられる）。無いと --check（PR の検査）で落ちる。",
    "name（アプリ名。上限 30 字）も省略できる。主言語の名前を別のアプリが使っている言語は、ここで別の名前にする。",
    "subtitle（サブタイトル。上限 30 字）も省略できる。省略すると App Store Connect 側の値を残す。",
    "初期値は Tools/upload_metadata.py --export で App Store Connect の現在値を取り込んだもの。",
]
WHATS_NEW_COMMENT = [
    "App Store の「このバージョンの新機能」（whatsNew）。ファイル名のバージョンにだけ反映する。上限 4000 字。",
    "キーはこのリポジトリの言語コード（AppStore/languages.json の language）。全言語ぶん書く。",
]


def load_shared(directory: Path) -> tuple[dict[str, str], list[str]]:
    path = directory / SHARED_FILE
    if not path.is_file():
        return {}, [f"{path} がありません"]
    raw = json.loads(path.read_text(encoding="utf-8"))
    problems = []
    attributes = {}
    # supportUrl は審査で実際に開かれるので必須。marketingUrl も入れ忘れに気づきにくいので必須にする。
    # privacyPolicyUrl は全言語の App 情報で審査に必須（空の言語があると提出できない）
    for key, required in (("supportUrl", True), ("marketingUrl", True), (PRIVACY_POLICY_FIELD, True)):
        value = raw.get(key)
        if isinstance(value, str) and value.strip():
            if not value.startswith("https://"):
                problems.append(f"{path}: {key} は https:// で始まる URL にしてください")
            attributes[key] = value
        elif required:
            problems.append(f"{path}: {key} がありません")
    return attributes, problems


def load_review_notes(directory: Path) -> tuple[str | None, list[str]]:
    """審査メモを読む。ファイルが無ければ None（App Store Connect 側の値を残す）。"""
    path = directory / REVIEW_NOTES_FILE
    if not path.is_file():
        return None, []
    # 末尾の改行の有無で毎回差分が出ないよう、前後の空白は落として比べる
    notes = path.read_text(encoding="utf-8").strip()
    if not notes:
        return None, [f"{path} が空です（使わないならファイルごと消す）"]
    if len(notes) > REVIEW_NOTES_LIMIT:
        return None, [f"{path} が {len(notes)} 字あります（上限 {REVIEW_NOTES_LIMIT} 字）"]
    return notes, []


def load_whats_new(directory: Path, targets: list[Language]) -> tuple[dict[str, dict[str, str]], list[str]]:
    """バージョンごとの新機能の文（バージョン → 言語 → 文）を読む。ディレクトリが無ければ空。"""
    folder = directory / WHATS_NEW_DIR
    if not folder.is_dir():
        return {}, []

    known = {language.language for language in languages()}
    result: dict[str, dict[str, str]] = {}
    problems: list[str] = []
    for path in sorted(folder.glob("*.json")):
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as error:
            problems.append(f"{path} が JSON として読めません: {error}")
            continue
        if not isinstance(raw, dict):
            problems.append(f"{path}: 言語コードをキーにしたオブジェクトで書いてください")
            continue
        unknown = [key for key in raw if key != "_comment" and key not in known]
        if unknown:
            problems.append(f"{path}: languages.json に無い言語があります: {', '.join(unknown)}")
        texts: dict[str, str] = {}
        for target in targets:
            text = raw.get(target.language)
            if not (isinstance(text, str) and text.strip()):
                problems.append(f"{path}: {target.language} がありません")
            elif len(text) > WHATS_NEW_LIMIT:
                problems.append(f"{path}: {target.language} が {len(text)} 字あります（上限 {WHATS_NEW_LIMIT} 字）")
            else:
                texts[target.language] = text
        result[path.stem] = texts
    return result, problems


def apply_review_notes(client, version_id: str, notes: str, dry_run: bool) -> None:
    """そのバージョンの審査メモを `notes` にする。審査情報がまだ無ければ作る。"""
    detail = client.review_detail(version_id)
    if detail is None:
        client.create_review_detail(version_id, {"notes": notes})
        print(f"  審査メモ: {'審査情報を作って書き込む予定' if dry_run else '審査情報を作って書き込み'}")
        for line in describe_changes({}, {"notes": notes}):
            print(line)
        return

    changes = describe_changes({"notes": (detail["attributes"].get("notes") or "").strip()}, {"notes": notes})
    if not changes:
        print("  審査メモ: 変更なし")
        return
    print(f"  審査メモ: {'書き込む予定' if dry_run else '書き込み'}")
    for line in changes:
        print(line)
    if not dry_run:
        client.patch(
            f"/v1/appStoreReviewDetails/{detail['id']}",
            {"data": {"type": "appStoreReviewDetails", "id": detail["id"], "attributes": {"notes": notes}}},
        )


def apply_app_info(client, app_id: str, targets: list[Language], values: dict[str, dict[str, str]],
                   missing_locales: str, dry_run: bool, heading: str) -> list[str]:
    """言語ごとの App 情報（iOS / macOS で共通）を `values`（言語 → 項目 → 値）にし、書き込めなかった差分を返す。

    App 情報に無い言語は、`missing_locales` が create で、その言語の `name` を指定しているときだけ作る。
    説明文の言語を先に作ると、App Store Connect が主言語の名前で App 情報を作り、その名前を別のアプリが
    使っている言語では 409（STATE_ERROR.DUPLICATE_NAME）になるため、説明文の言語を追加する前に呼ぶ。
    `name` を指定していない言語は、説明文の言語を追加したときに App Store Connect が App 情報を作るので、
    そのあとでもう一度呼んでプライバシーポリシー URL などをそろえる。

    片方の platform を審査に出したあとは App 情報が審査中になり書き込めない。そのときは書き込まずに
    現在値と比べ、違う項目を返す（説明文などの反映は止めない）。
    """
    info, editable = client.current_app_info(app_id)
    available = client.app_info_localizations(info["id"])
    state = info["attributes"].get("state") or info["attributes"].get("appStoreState") or ""
    print(heading if editable else f"{heading}: App 情報が {state} のため書き込めません。現在値と比べるだけにします")
    problems: list[str] = []
    for target in targets:
        wanted = values.get(target.language)
        if not wanted:
            continue
        label = f"{target.language} → {target.store_locale}"
        entry = available.get(target.store_locale)
        if entry is None:
            if not editable:
                problems.append(f"App 情報（{state}）に {target.store_locale} がありません")
                print(f"  {label}: App 情報に無い言語です（書き込めない状態）")
            elif missing_locales != "create":
                print(f"  {label}: App 情報に無い言語なので飛ばします（追加するなら --missing-locales create）")
            elif APP_NAME_FIELD not in wanted:
                print(f"  {label}: App 情報に無い言語です。説明文の言語を追加したあとでそろえます")
            else:
                client.create_app_info_localization(info["id"], target.store_locale, wanted)
                print(f"  {label}: {'言語を追加して書き込む予定' if dry_run else '言語を追加して書き込み'}")
                for line in describe_changes({}, wanted):
                    print(line)
            continue
        changes = describe_changes(entry["attributes"], wanted)
        if not changes:
            print(f"  {label}: 変更なし（{entry['attributes'].get(APP_NAME_FIELD) or ''}）")
            continue
        if not editable:
            problems.append(f"App 情報（{state}）の {target.store_locale} が手元と違います")
            print(f"  {label}: 手元と違いますが、書き込めない状態です")
            for line in changes:
                print(line)
            continue
        print(f"  {label}: {'書き込む予定' if dry_run else '書き込み'}")
        for line in changes:
            print(line)
        if not dry_run:
            client.patch(
                f"/v1/appInfoLocalizations/{entry['id']}",
                {"data": {"type": "appInfoLocalizations", "id": entry["id"], "attributes": wanted}},
            )
    return problems


def load(directory: Path, target: Language, shared: dict[str, str]) -> tuple[dict[str, str] | None, list[str]]:
    """1 言語ぶんの書き込む値を読む。問題があれば値の代わりに理由を返す。"""
    path = directory / f"{target.language}.json"
    if not path.is_file():
        return None, [f"{path} がありません"]
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as error:
        return None, [f"{path} が JSON として読めません: {error}"]

    problems: list[str] = []
    attributes: dict[str, str] = {}

    # アプリ名とサブタイトルは任意。書いたなら空にはしない（空にしたいのか書き忘れかを区別できないため）
    for field in (APP_NAME_FIELD, SUBTITLE_FIELD):
        value = raw.get(field)
        if value is None:
            continue
        if isinstance(value, str) and value.strip():
            attributes[field] = value
        else:
            problems.append(f"{path}: {field} が空です（使わないなら項目ごと消す）")

    description = raw.get("description")
    if isinstance(description, str) and description.strip():
        attributes["description"] = description
    else:
        problems.append(f"{path}: description がありません")

    keywords = raw.get("keywords")
    if isinstance(keywords, list) and keywords:
        # App Store Connect にはカンマ区切りの 1 本の文字列として渡す。
        # 区切りのあとに空白を入れると、そのぶん 100 字の枠を食うので詰めて繋ぐ。
        attributes["keywords"] = ",".join(str(keyword).strip() for keyword in keywords)
    else:
        problems.append(f"{path}: keywords がありません（配列で書く）")

    # 省略すると App Store Connect 側の空のままになっても気づけないので必須にする
    promotional_text = raw.get("promotionalText")
    if isinstance(promotional_text, str) and promotional_text.strip():
        attributes["promotionalText"] = promotional_text
    else:
        problems.append(f"{path}: promotionalText がありません")

    for field, limit in LIMITS.items():
        value = attributes.get(field, "")
        if len(value) > limit:
            problems.append(f"{path}: {field} が {len(value)} 字あります（上限 {limit} 字）")

    if problems:
        return None, problems
    return {**attributes, **shared}, []


def describe_changes(current: dict, new: dict[str, str]) -> list[str]:
    """現在値から変わる項目を、人が読める形で返す。長い文章は行単位の差分にする。"""
    lines: list[str] = []
    for field, value in new.items():
        before = current.get(field) or ""
        if before == value:
            continue
        if "\n" in before or "\n" in value:
            lines.append(f"    {field}:")
            diff = difflib.unified_diff(before.splitlines(), value.splitlines(), lineterm="", n=1)
            lines.extend(f"      {line}" for line in list(diff)[2:])
        else:
            lines.append(f"    {field}: {before or '（空）'} → {value}")
    return lines


# MARK: - export

def exported_shared(attributes: dict) -> dict:
    """App Store Connect の現在値から shared.json の中身を組み立てる。"""
    result = {
        key: attributes[key] for key in ("supportUrl", "marketingUrl", PRIVACY_POLICY_FIELD) if attributes.get(key)
    }
    return result


def exported_language(attributes: dict) -> dict:
    """App Store Connect の現在値から <言語>.json の中身を組み立てる。"""
    result: dict = {}
    for field in (APP_NAME_FIELD, SUBTITLE_FIELD):
        if attributes.get(field):
            result[field] = attributes[field]
    if attributes.get("promotionalText"):
        result["promotionalText"] = attributes["promotionalText"]
    result["description"] = attributes.get("description") or ""
    result["keywords"] = [
        keyword.strip() for keyword in (attributes.get("keywords") or "").split(",") if keyword.strip()
    ]
    return result


def write_json(path: Path, body: dict, default_comment: list[str]) -> None:
    """`_comment` を先頭に置いて書き出す。既にあるファイルの `_comment` は引き継ぐ。"""
    comment = default_comment
    if path.is_file():
        try:
            existing = json.loads(path.read_text(encoding="utf-8")).get("_comment")
            if isinstance(existing, list) and existing:
                comment = existing
        except json.JSONDecodeError:
            pass
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({"_comment": comment, **body}, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def exported_whats_new(targets: list[Language], current: dict[str, dict[str, dict]],
                       versions: dict[str, str]) -> tuple[dict[str, dict[str, str]], list[str]]:
    """platform ごとの現在値から、バージョン → 言語 → 新機能の文を組み立てる。

    新機能の文はバージョンごとに別物なので、platform の間では同じバージョン同士だけを比べ、
    食い違いがあればその差分を返す。
    """
    result: dict[str, dict[str, str]] = {}
    owners: dict[str, str] = {}
    conflicts: list[str] = []
    for platform, locales in current.items():
        version = versions[platform]
        texts = {
            target.language: locales[target.store_locale]["whatsNew"]
            for target in targets if (locales.get(target.store_locale) or {}).get("whatsNew")
        }
        if version not in result:
            result[version] = texts
            owners[version] = platform
            continue
        keys = sorted(set(result[version]) | set(texts))
        lines = describe_changes({key: result[version].get(key, "") for key in keys},
                                 {key: texts.get(key, "") for key in keys})
        if lines:
            conflicts.append(f"  新機能 {version}: {owners[version]} と {platform} で値が違います")
            conflicts.extend(lines)
    return result, conflicts


def read_local_json(path: Path) -> dict:
    """手元の JSON（新機能のファイルや shared.json）の `_comment` 以外の中身。無い・読めないときは空。"""
    if not path.is_file():
        return {}
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError:
        return {}
    if not isinstance(raw, dict):
        return {}
    return {key: value for key, value in raw.items() if key != "_comment"}


def export(directory: Path, targets: list[Language], current: dict[str, dict[str, dict]],
           review_notes: dict[str, str], versions: dict[str, str]) -> int:
    """platform ごとの現在値（platform → store_locale → attributes）を AppStore/metadata に書き出す。

    `review_notes` は platform → 審査メモ。空のものは書き出さない。
    `versions` は platform → バージョン名。新機能の文は `whats_new/<バージョン名>.json` に書き出す。

    both のときは iOS と macOS で値が食い違うことがある（別々に手で編集してきたため）。
    どちらを正にするかは人が決めることなので、食い違いがあれば書き出さずに差分を出して止める。
    """
    platforms_found = list(current)
    if not platforms_found:
        print("書き出せる現在値がありません")
        return 1

    conflicts: list[str] = []
    first = platforms_found[0]
    for other in platforms_found[1:]:
        for target in targets:
            before = current[first].get(target.store_locale, {})
            after = current[other].get(target.store_locale, {})
            lines = describe_changes(before, {
                field: after.get(field) or ""
                for field in ("description", "keywords", "promotionalText", "supportUrl", "marketingUrl")
            })
            if lines:
                conflicts.append(f"  {target.store_locale}: {first} と {other} で値が違います")
                conflicts.extend(lines)
        lines = describe_changes({"notes": review_notes.get(first, "")}, {"notes": review_notes.get(other, "")})
        if lines:
            conflicts.append(f"  審査メモ: {first} と {other} で値が違います")
            conflicts.extend(lines)
    whats_new, whats_new_conflicts = exported_whats_new(targets, current, versions)
    conflicts.extend(whats_new_conflicts)
    if conflicts:
        print("platform の間で現在値が食い違っているため書き出しません。--platform で片方を選んでください。")
        print("\n".join(conflicts))
        return 1

    values = current[first]
    missing = [target.store_locale for target in targets if target.store_locale not in values]
    if missing:
        print(f"App Store Connect に無い言語なので書き出せません: {', '.join(missing)}")
        return 1

    shared_source = values[targets[0].store_locale]
    shared_body = exported_shared(shared_source)
    if PRIVACY_POLICY_FIELD not in shared_body:
        # App 情報を読めなかった（または空だった）ときに手元の値まで消すと、必須の項目が抜けて --check で落ちるので残す
        local = read_local_json(directory / SHARED_FILE).get(PRIVACY_POLICY_FIELD)
        if local:
            shared_body[PRIVACY_POLICY_FIELD] = local
            print(f"  {SHARED_FILE}: {PRIVACY_POLICY_FIELD} は App Store Connect から読めなかったので、手元の値を残します")
    write_json(directory / SHARED_FILE, shared_body, SHARED_COMMENT)
    print(f"  {SHARED_FILE}: {json.dumps(shared_body, ensure_ascii=False)}")
    for target in targets:
        current_values = values[target.store_locale]
        local = read_local_json(directory / f"{target.language}.json")
        if SUBTITLE_FIELD not in current_values and local.get(SUBTITLE_FIELD):
            # サブタイトルは空のこともあるので、読めた（キーがある）のに空なら空として書き出し、
            # App 情報を読めなかった（キーが無い）ときだけ手元の値を残す
            current_values = {**current_values, SUBTITLE_FIELD: local[SUBTITLE_FIELD]}
            print(f"  {target.language}.json: {SUBTITLE_FIELD} は App Store Connect から読めなかったので、手元の値を残します")
        body = exported_language(current_values)
        if APP_NAME_FIELD not in body:
            # App 情報を読めなかったときに手元の名前まで消すと、主言語の名前が使えない言語（en / zh-Hans）を
            # 次に追加するときに 409（STATE_ERROR.DUPLICATE_NAME）を避けられなくなるので残す
            local_name = local.get(APP_NAME_FIELD)
            if local_name:
                body = {APP_NAME_FIELD: local_name, **body}
                print(f"  {target.language}.json: {APP_NAME_FIELD} は App Store Connect から読めなかったので、手元の値を残します")
        write_json(directory / f"{target.language}.json", body, LANGUAGE_COMMENT)
        print(f"  {target.language}.json（{target.store_locale}）:")
        for line in json.dumps(body, ensure_ascii=False, indent=2).splitlines():
            print(f"    {line}")
    for version, texts in whats_new.items():
        if not texts:
            continue
        path = directory / WHATS_NEW_DIR / f"{version}.json"
        # 言語を絞って書き出したときに、選んでいない言語の文を消さないよう既存のファイルに重ねる
        merged = {**read_local_json(path), **texts}
        write_json(path, merged, WHATS_NEW_COMMENT)
        kept = len(merged) - len(texts)
        print(f"  {WHATS_NEW_DIR}/{path.name}: {len(texts)} 言語"
              + (f"（ほかの {kept} 言語は手元の値を残しました）" if kept else ""))
    if review_notes.get(first):
        (directory / REVIEW_NOTES_FILE).write_text(review_notes[first] + "\n", encoding="utf-8")
        print(f"  {REVIEW_NOTES_FILE}: {len(review_notes[first])} 字")
    elif (directory / REVIEW_NOTES_FILE).is_file():
        # 消すと次の upload で App Store Connect 側の値を残す扱いになり、意図が変わるので手元のファイルは触らない
        print(f"  {REVIEW_NOTES_FILE}: App Store Connect 側が空のため書き出しません。"
              "手元のファイルは残っているので、次の upload でその内容が反映されます")
    print(f"書き出しました: {directory}（{first} の現在値）")
    return 0


# MARK: - main

def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--metadata-dir", type=Path, default=METADATA_DIR, help="<ここ>/<言語>.json を読む")
    parser.add_argument("--languages", help="対象の言語（カンマ区切り）。省略すると全言語")
    parser.add_argument("--platform", choices=("ios", "macos", "both"), default="both",
                        help="反映先のプラットフォーム。既定は both（iOS と macOS の両バージョン）")
    parser.add_argument("--bundle-id", help="省略すると project.pbxproj から読む")
    parser.add_argument("--app-version", help="反映先のバージョン。省略すると編集できるバージョンを自動で選ぶ")
    parser.add_argument("--key-id", default=os.environ.get("APP_STORE_CONNECT_KEY_ID"))
    parser.add_argument("--issuer-id", default=os.environ.get("APP_STORE_CONNECT_ISSUER_ID"))
    parser.add_argument(
        "--private-key",
        type=Path,
        default=os.environ.get("APP_STORE_CONNECT_PRIVATE_KEY_PATH"),
        help="App Store Connect API Key の .p8",
    )
    parser.add_argument(
        "--missing-locales",
        choices=("fail", "skip", "create"),
        default="fail",
        help="App Store Connect にその言語が無いときの扱い。"
             "fail: 止める（既定） / skip: 飛ばす / create: その言語を追加してから反映する",
    )
    parser.add_argument("--check", action="store_true",
                        help="App Store Connect につながず、手元のファイルの欠損と文字数だけ見る")
    parser.add_argument("--dry-run", action="store_true", help="何も書き換えず、現在値との差分だけ出す")
    parser.add_argument("--export", action="store_true",
                        help="App Store Connect の現在値を AppStore/metadata の JSON に書き出す（反映はしない）")
    args = parser.parse_args()

    targets = languages(parse_list(args.languages))
    target_platforms = platforms(args.platform)

    entries: list[tuple[Language, dict[str, str]]] = []
    review_notes: str | None = None
    whats_new: dict[str, dict[str, str]] = {}
    if not args.export:
        shared, problems = load_shared(args.metadata_dir)
        review_notes, issues = load_review_notes(args.metadata_dir)
        problems.extend(issues)
        whats_new, issues = load_whats_new(args.metadata_dir, targets)
        problems.extend(issues)
        for target in targets:
            attributes, issues = load(args.metadata_dir, target, shared)
            problems.extend(issues)
            if attributes:
                entries.append((target, attributes))
        if problems:
            raise SystemExit("\n".join(problems))

    if args.check:
        for target, attributes in entries:
            counts = " / ".join(
                f"{field} {len(attributes[field])} 字" for field in LIMITS if field in attributes
            )
            print(f"  {target.language}: {counts}")
        for version_string, texts in whats_new.items():
            longest = max((len(text) for text in texts.values()), default=0)
            print(f"  新機能 {version_string}: {len(texts)} 言語（最長 {longest} 字）")
        if review_notes is not None:
            print(f"  審査メモ: {len(review_notes)} 字")
        print(f"問題なし: {len(entries)} 言語")
        return 0

    missing_key = [
        name for name, value in
        [("--key-id", args.key_id), ("--issuer-id", args.issuer_id), ("--private-key", args.private_key)]
        if not value
    ]
    if missing_key:
        raise SystemExit(f"認証情報が足りません: {', '.join(missing_key)}")

    from app_store_connect import ApiError, AppStoreConnect

    # export は読むだけなので、何も書き込まない dry_run として振る舞わせる
    client = AppStoreConnect(
        args.key_id, args.issuer_id, Path(args.private_key).read_text(), dry_run=args.dry_run or args.export
    )

    app = client.find_app(args.bundle_id or bundle_id())
    if args.dry_run:
        print("--dry-run: App Store Connect には何も書き込みません")

    # アプリ名・サブタイトル・プライバシーポリシー URL はバージョンではなく App 情報（iOS / macOS で共通）にあるので、
    # platform ごとの処理の前に 1 回だけ扱う。説明文の言語を追加する前に、指定した名前で App 情報の言語を作っておく
    app_info: dict[str, dict[str, str]] = {}
    for target, attributes in entries:
        fields = {field: attributes.pop(field) for field in APP_INFO_FIELDS if field in attributes}
        if fields:
            app_info[target.language] = fields
    current_app_info: dict[str, dict[str, str]] = {}
    failures: list[str] = []
    if args.export:
        try:
            info, _ = client.current_app_info(app["id"])
            current_app_info = {
                locale: {field: entry["attributes"].get(field) or "" for field in APP_INFO_FIELDS}
                for locale, entry in client.app_info_localizations(info["id"]).items()
            }
        except (SystemExit, ApiError) as error:
            print(f"アプリ名・サブタイトル・プライバシーポリシー URL は書き出しません: {error}")
    elif app_info:
        failures.extend(apply_app_info(
            client, app["id"], [target for target, _ in entries], app_info, args.missing_locales, args.dry_run,
            "App 情報（アプリ名・サブタイトル・プライバシーポリシー URL。iOS / macOS で共通）",
        ))

    # platform ごとにバージョンは別物なので、片方に編集できるバージョンが無くても
    # もう片方は進める。失敗は最後にまとめて非ゼロで返す
    created: dict[str, Language] = {}
    exported: dict[str, dict[str, dict]] = {}
    exported_notes: dict[str, str] = {}
    exported_versions: dict[str, str] = {}
    skipped: list[str] = []
    applied = 0
    for platform in target_platforms:
        try:
            version = client.find_version(app["id"], args.app_version, platform)
        except SystemExit as error:
            print(f"[{platform}] {error}")
            failures.append(f"{platform}: {error}")
            continue
        version_string = version["attributes"]["versionString"]
        print(f"対象: {app['attributes']['name']} {version_string} "
              f"({version['attributes']['appStoreState']}) / {platform}")

        available = client.localization_entries(version["id"])
        if args.export:
            exported[platform] = {
                locale: {**entry["attributes"], **current_app_info.get(locale, {})}
                for locale, entry in available.items()
            }
            exported_versions[platform] = version_string
            for locale in available:
                print(f"  {locale}: 現在値を読みました")
            try:
                detail = client.review_detail(version["id"])
            except ApiError as error:
                # 止めずにほかの platform も読む。both で片方を読めなければ、export は書き出さずに止まる
                print(f"  審査メモ: 読めませんでした（{error}）")
                failures.append(f"{platform}: 審査メモを読めませんでした: {error}")
                continue
            exported_notes[platform] = ((detail or {}).get("attributes", {}).get("notes") or "").strip()
            print(f"  審査メモ: {'現在値を読みました' if exported_notes[platform] else '空です'}")
            continue

        # 新機能の文は、このバージョン名のファイルがあるときだけ書き込む
        version_whats_new = whats_new.get(version_string)
        if version_whats_new is None:
            print(f"  新機能: {WHATS_NEW_DIR}/{version_string}.json が無いので App Store Connect 側の値を残します")

        # スクリーンショットのときと同じく、書き込む前に全言語ぶんの前提を確かめる
        plan: list[tuple[Language, dict[str, str], dict | None]] = []
        missing_locales: list[str] = []
        for target, attributes in entries:
            if version_whats_new is not None:
                # 読み込み時に全言語そろっていることを確かめてある
                attributes = {**attributes, "whatsNew": version_whats_new[target.language]}
            localization = available.get(target.store_locale)
            if localization is None:
                if args.missing_locales == "create":
                    plan.append((target, attributes, None))
                elif args.missing_locales == "skip":
                    print(f"  飛ばす — {target.language}: {target.store_locale} が {version_string} にありません")
                    skipped.append(f"{platform} {target.language}")
                else:
                    missing_locales.append(f"{target.language} → {target.store_locale}")
                continue
            plan.append((target, attributes, localization))

        if missing_locales:
            message = (
                f"App Store Connect の {version_string}（{platform}）に無い言語: {', '.join(missing_locales)}。"
                "App Store Connect でこれらの言語を追加してから実行するか、"
                "--missing-locales create（追加してから反映）か "
                "--missing-locales skip（飛ばす）を付けてください。"
            )
            print(f"  {message}")
            failures.append(f"{platform}: {message}")
            continue

        for target, attributes, localization in plan:
            label = f"{target.language} → {target.store_locale}"
            if localization is None:
                client.create_localization(version["id"], target.store_locale, attributes)
                created[target.language] = target
                print(f"  {label}: {'言語を追加して書き込む予定' if args.dry_run else '言語を追加して書き込み'}")
                for line in describe_changes({}, attributes):
                    print(line)
                applied += 1
                continue

            changes = describe_changes(localization["attributes"], attributes)
            if not changes:
                print(f"  {label}: 変更なし")
                applied += 1
                continue
            print(f"  {label}: {'書き込む予定' if args.dry_run else '書き込み'}")
            for line in changes:
                print(line)
            if not args.dry_run:
                client.patch(
                    f"/v1/appStoreVersionLocalizations/{localization['id']}",
                    {
                        "data": {
                            "type": "appStoreVersionLocalizations",
                            "id": localization["id"],
                            "attributes": attributes,
                        }
                    },
                )
            applied += 1

        if review_notes is not None:
            apply_review_notes(client, version["id"], review_notes, args.dry_run)

    # 説明文の言語を追加すると、App Store Connect が主言語の名前で App 情報の言語を作る（プライバシーポリシー URL が
    # 入らないことがあり、審査に出せなくなる）。追加した言語の App 情報も、もう一度そろえる
    if created and app_info:
        if args.dry_run:
            print(f"App 情報（言語を追加したあと）: {', '.join(created)} の App 情報もそろえる予定")
        else:
            failures.extend(apply_app_info(
                client, app["id"], list(created.values()), app_info, "fail", False, "App 情報（言語を追加したあと）",
            ))

    if args.export:
        if failures and len(target_platforms) > 1:
            # 片方しか読めていないと platform 間の食い違いを確かめられない。
            # 比べていない値を「both の現在値」として取り込ませないよう、書き出さずに止める
            print("一部の platform の現在値を読めなかったため、食い違いを確かめられません。書き出しません。"
                  "--platform で片方を選んでください。")
            status = 1
        else:
            status = export(args.metadata_dir, targets, exported, exported_notes, exported_versions)
    else:
        print(f"完了: {applied} 件（platform × 言語）")
        if skipped:
            print(f"飛ばした言語: {', '.join(skipped)}")
        status = 0

    if failures:
        print("うまくいかなかったものがあります:")
        for failure in failures:
            print(f"  {failure}")
        return 1
    return status


if __name__ == "__main__":
    sys.exit(main())
