# GRAYBOX — Unreal Engine 5.9 (C++)

Native Unreal C++ port of GRAYBOX, now the main project.

## Open / build
1. Open `graybox.uproject` with Unreal Engine 5.9 (Linux). The `Graybox` module builds automatically, or:
   ```
   <UE_ROOT>/Engine/Build/BatchFiles/Linux/Build.sh GrayboxEditor Linux Development -project="<this dir>/graybox.uproject" -waitmutex
   ```
2. Editor map and game mode are already configured: `/Game/GB_Arena` + `/Script/Graybox.GrayboxGameMode`.
3. Standalone play: `UnrealEditor graybox.uproject -game -windowed -resx=1280 -resy=720`
4. Smoke test: add `-GBTest` and watch `Saved/Logs/graybox.log` for `GBTEST ...` lines.

The arena, people, gore, weapons and HUD are all procedural C++ — the only map asset is `Content/GB_Arena.umap` (lighting + sky, no template content required).

See `PORTING.md` for what is ported and what remains (War mode, menu, audio, full AI/animation).
