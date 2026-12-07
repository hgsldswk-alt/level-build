"""xcresult attachments are authoritative; simulator test runner cannot always write host SHOTS_DIR."""
import pathlib
import shutil
import subprocess
import sys

result, output = sys.argv[1:3]
folder = pathlib.Path(output)
folder.mkdir(parents=True, exist_ok=True)
subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", result,
                "--output-path", str(folder)], check=True)
pngs = list(folder.glob("**/*.png"))
if not pngs:
    sys.exit("界面测试没有导出 PNG 截图")
for index, path in enumerate(sorted(pngs), 1):
    if path.parent != folder:
        shutil.copy2(path, folder / f"{index:03d}-{path.name}")
# 12-06：再按附件名另存一份（zh-Hans-01-home-light.png / pt-BR-03-slope-target.png），否则分不出语言
import json
import re
named = 0
pattern = re.compile(r"^((?:[a-z]{2}(?:-[A-Za-z]{2,4})?-)?\d{2}-[a-z-]+)(?=[_.]|$)")
manifest = folder / "manifest.json"
if manifest.is_file():
    for test in json.loads(manifest.read_text(encoding="utf-8")):
        for attachment in test.get("attachments", []):
            match = pattern.match(attachment.get("suggestedHumanReadableName", ""))
            source = folder / attachment.get("exportedFileName", "")
            if match and source.suffix.lower() == ".png" and source.is_file():
                shutil.copy2(source, folder / f"{match[1]}.png")
                named += 1
print(f"已导出 {len(pngs)} 张界面测试截图到 {folder}，其中按名字另存 {named} 张")
