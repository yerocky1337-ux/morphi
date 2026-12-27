# -*- mode: python ; coding: utf-8 -*-


a = Analysis(
    ['nora_gui.py'],
    pathex=[],
    binaries=[],
    datas=[
        ('data', 'data'),
        # Веб-версия живёт рядом с настольной: те же templates и
        # static нужны, если запустить mini_nora.py из комплекта.
        ('templates', 'templates'),
        ('static', 'static'),
    ],
    # nora_web импортируется внутри функций nora_core, поэтому
    # статический анализ PyInstaller его не находит. Без этой
    # строки собранное приложение падало бы на любом свободном
    # вопросе: «kto takie rimljane» — ModuleNotFoundError.
    hiddenimports=['nora_analytics', 'nora_web', 'flask', 'requests'],
    hookspath=[],
    hooksconfig={},
    runtime_hooks=[],
    excludes=[],
    noarchive=False,
    optimize=0,
)
pyz = PYZ(a.pure)

exe = EXE(
    pyz,
    a.scripts,
    a.binaries,
    a.datas,
    [],
    name='Mini Nora',
    debug=False,
    bootloader_ignore_signals=False,
    strip=False,
    upx=True,
    upx_exclude=[],
    runtime_tmpdir=None,
    console=False,
    disable_windowed_traceback=False,
    argv_emulation=False,
    target_arch=None,
    codesign_identity=None,
    entitlements_file=None,
)
app = BUNDLE(
    exe,
    name='Mini Nora.app',
    icon='static/icon.icns',
    bundle_identifier='ru.homechat.mininora',
)
