# Аватар Норы (3D)

Сборка в Blender 5.3.1:

```sh
BLENDER="$HOME/Applications/Blender.app/Contents/MacOS/Blender"
mkdir -p build/NoraAvatar
"$BLENDER" --background --factory-startup --python-exit-code 1 --python Tools/NoraAvatar/build_nora_avatar.py -- build/NoraAvatar
```

Выход:
- `NoraAvatar.glb` (риг из 20 костей, морфы `Blink`/`Open`/`Smile`, 14 клипов на 60 fps, встроенные PNG-текстуры 512×512)
- `NoraAvatar.png` (студийный рендер Cycles 1536×1536 с прозрачным фоном)
- `NoraAvatar_closeup.png`, `NoraAvatar_side.png`, `NoraAvatar_back.png` (дополнительные ракурсы 1024×1024)
- `clips.json`
