# tools/dart_patcher.py
# -*- coding: utf-8 -*-
"""
أداة تعديلات آمنة على ملفات Dart بدون مشاكل توسّع المتغيرات التي تحصل في PowerShell.
تستخدم UTF-8 وتعمل موضعيًا على أول return ListTile(...) داخل الملف المستهدف.

الاستخدام:
    python tools/dart_patcher.py add-trailing lib/screens/cart_screen.dart
"""

import sys
import re
import shutil
from pathlib import Path
from datetime import datetime


def backup(p: Path) -> Path:
    """أنشئ نسخة احتياطية بجانب الملف."""
    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    bak = p.with_name(p.name + f".bak_py_{stamp}")
    shutil.copyfile(p, bak)
    return bak


def add_trailing(file_path: Path) -> None:
    """
    يضيف trailing: Row([... + / - / delete ...]) إلى أول ListTile مُعاد من itemBuilder،
    بدون لمس بقية الوسائط.
    """
    txt = file_path.read_text(encoding="utf-8")

    # طابق أول return ListTile(...)
    m = re.search(r"return\s+ListTile\s*\(\s*([\s\S]*?)\)\s*;", txt, re.DOTALL)
    if not m:
        sys.exit("✖ لم أجد 'return ListTile(...)' — أعطني مقطع itemBuilder لأطوّع الأداة.")

    args = m.group(1)

    # لو فيه trailing أصلًا، لا نكرر
    if re.search(r"\btrailing\s*:", args):
        print("ℹ توجد trailing مسبقًا — لم ألمس شيئًا.")
        return

    trailing = """
  trailing: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      // زر إنقاص
      IconButton(
        tooltip: 'نقصان',
        icon: const Icon(Icons.remove),
        onPressed: () {
          setState(() {
            final current = items[i]["qty"] as int;
            final newQty = (current > 1) ? current - 1 : 1;
            items[i]["qty"] = newQty;
          });
        },
      ),
      // عرض الكمية
      Text('x$qty', style: const TextStyle(fontWeight: FontWeight.w600)),
      // زر زيادة
      IconButton(
        tooltip: 'زيادة',
        icon: const Icon(Icons.add),
        onPressed: () {
          setState(() {
            final current = items[i]["qty"] as int;
            items[i]["qty"] = current + 1;
          });
        },
      ),
      // زر حذف
      IconButton(
        tooltip: 'حذف',
        icon: const Icon(Icons.delete_outline, color: Colors.red),
        onPressed: () {
          setState(() {
            items.removeAt(i);
          });
        },
      ),
    ],
  ),
""".strip("\n")

    # أضف فاصلة في نهاية الوسائط إن لم توجد
    args_stripped = args.rstrip()
    if not args_stripped.endswith(","):
        args_stripped += ",\n"

    new_tile = "return ListTile(\n" + args_stripped + trailing + "\n);"

    start, end = m.span()
    new_txt = txt[:start] + new_tile + txt[end:]
    file_path.write_text(new_txt, encoding="utf-8")
    print("✔ أُضيفت أزرار + / - / حذف إلى ListTile.trailing")


def main():
    if len(sys.argv) != 3 or sys.argv[1] != "add-trailing":
        print("Usage: python tools/dart_patcher.py add-trailing lib/screens/cart_screen.dart")
        sys.exit(1)

    p = Path(sys.argv[2])
    if not p.exists():
        sys.exit(f"✖ الملف غير موجود: {p}")

    bak = backup(p)
    print(f"↺ Backup: {bak.name}")
    add_trailing(p)


if __name__ == "__main__":
    main()
