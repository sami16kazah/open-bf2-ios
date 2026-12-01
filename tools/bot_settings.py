#!/usr/bin/env python3
"""Bot count and skill for a copied Battlefield 2 installation (the PC twin of the app's sliders).

mods/bf2/AI/AIDefault.ai documents the switch: aiSettings.overrideMenuSettings 1 makes the AI use its own
bot count (setMaxNBots, humans not counted) and skill (0..1) in every game - singleplayer, co-op and LAN
hosting - instead of the menu's (singleplayer at 16 players otherwise forces 16). The co-op server
settings (sv.coopBotCount / sv.coopBotDifficulty) are kept in step.
    tools/bot_settings.py out/content <bots> <skill 0-100>
"""
import re
import sys
from pathlib import Path

BEGIN, END = "rem [OpenBF2 Android: bot settings]", "rem [/OpenBF2 Android: bot settings]"


def apply(game, bots, skill):
    for mod in sorted(Path(game, "mods").iterdir()):     # bf2 and xpack (Special Forces) alike
        if (mod / "AI/AIDefault.ai").is_file():
            apply_mod(mod, bots, skill)


def apply_mod(mod, bots, skill):
    ai = mod / "AI/AIDefault.ai"
    text = ai.read_text(encoding="latin-1").replace("\r\n", "\n")
    text = re.sub(re.escape(BEGIN) + r".*?" + re.escape(END) + r"\n?", "", text, flags=re.S)
    block = (f"{BEGIN}\naiSettings.overrideMenuSettings 1\naiSettings.setMaxNBots {bots}\n"
             f"aiSettings.maxBotsIncludeHumans 0\naiSettings.setBotSkill {skill / 100:.2f}\n{END}\n")
    # after the stock defaults, so it wins
    at = text.index("run BotNames.ai") if "run BotNames.ai" in text else len(text)
    ai.write_text((text[:at] + block + "\n" + text[at:]).replace("\n", "\r\n"), encoding="latin-1")
    server = mod / "Settings/ServerSettings.con"
    if not server.is_file():
        return
    lines = server.read_text(encoding="latin-1").replace("\r\n", "\n").split("\n")
    values = {"sv.coopBotCount": str(bots), "sv.coopBotDifficulty": str(skill)}
    out = []
    for line in lines:
        key = line.split()[0] if line.split() else ""
        out.append(f"{key} {values.pop(key)}" if key in values else line)
    out += [f"{k} {v}" for k, v in values.items()]
    server.write_text("\n".join(out), encoding="latin-1")


if __name__ == "__main__":
    apply(sys.argv[1], int(sys.argv[2]), int(sys.argv[3]))
    print("bots", sys.argv[2], "skill", sys.argv[3])
