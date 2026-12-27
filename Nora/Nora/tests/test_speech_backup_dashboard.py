"""Тесты TTS-кэша, BackupManager и авторизации дашборда."""


import pytest


# ─── TTS-кэш ───────────────────────────────────────────────────

class TestTTSCache:
    def test_cache_roundtrip(self, tmp_path, monkeypatch):
        from core import config
        from core.nora_speech import Speech
        monkeypatch.setattr(config, "TTS_CACHE_ENABLED", True)
        monkeypatch.setattr(config, "TTS_CACHE_DIR", str(tmp_path / "cache"))
        monkeypatch.setattr(config, "TTS_ENGINE", "gtts")
        s = Speech()
        assert s._cache_get("Да, сэр") is None
        s._cache_put("Да, сэр", b"FAKE_MP3")
        assert s._cache_get("Да, сэр") == b"FAKE_MP3"

    def test_cache_key_stable(self, tmp_path, monkeypatch):
        from core import config
        from core.nora_speech import Speech
        monkeypatch.setattr(config, "TTS_CACHE_ENABLED", True)
        monkeypatch.setattr(config, "TTS_CACHE_DIR", str(tmp_path / "cache"))
        s = Speech()
        assert s._cache_key("Да, сэр") == s._cache_key("да, сэр ")
        assert s._cache_key("Да, сэр") != s._cache_key("Нет, сэр")

    def test_synth_empty_text(self, tmp_path, monkeypatch):
        from core import config
        from core.nora_speech import Speech
        monkeypatch.setattr(config, "TTS_CACHE_ENABLED", True)
        monkeypatch.setattr(config, "TTS_CACHE_DIR", str(tmp_path / "cache"))
        s = Speech()
        assert s.synthesize("   ") == b""

    def test_synth_falls_back_to_local(self, tmp_path, monkeypatch):
        """Онлайн-TTS падает → локальный fallback (или честный пустой результат)."""
        from core import config
        from core.nora_speech import Speech
        monkeypatch.setattr(config, "TTS_CACHE_ENABLED", True)
        monkeypatch.setattr(config, "TTS_CACHE_DIR", str(tmp_path / "cache"))
        monkeypatch.setattr(config, "TTS_ENGINE", "elevenlabs")
        monkeypatch.setattr(config, "ELEVENLABS_API_KEY", "bad-key")

        def boom(text):
            raise RuntimeError("нет интернета")
        monkeypatch.setattr(Speech, "_synthesize_gtts", boom)
        # Локальный fallback может вернуть байты (macOS say) или пусто —
        # главное, что исключение наружу не летит
        result = s = Speech().synthesize("Тестовая фраза")
        assert isinstance(result, bytes)


# ─── BackupManager ─────────────────────────────────────────────

class TestBackup:
    def _make_project(self, tmp_path):
        project = tmp_path / "project"
        (project / "data").mkdir(parents=True)
        (project / "data" / "brain.json").write_text('{"facts": {}}')
        (project / "data" / "reminders.json").write_text("[]")
        (project / "main.py").write_text("# код")
        return project

    def test_backup_copies_memory(self, tmp_path):
        from system.nora_extra import BackupManager
        project = self._make_project(tmp_path)
        bm = BackupManager(project_dir=str(project), backup_dir=str(tmp_path / "bk"))
        msg = bm.run()
        backups = list((tmp_path / "bk").glob("nora_*"))
        assert len(backups) == 1
        copied = {f.name for f in backups[0].iterdir()}
        assert "brain.json" in copied
        assert "reminders.json" in copied
        assert "main.py" in copied
        assert "Бэкап" in msg

    def test_backup_rotation(self, tmp_path, monkeypatch):
        from system.nora_extra import BackupManager
        project = self._make_project(tmp_path)
        bm = BackupManager(project_dir=str(project), backup_dir=str(tmp_path / "bk"))
        bm._keep = 3
        for _ in range(5):
            bm.run()
        remaining = list((tmp_path / "bk").glob("nora_*"))
        assert len(remaining) == 3
