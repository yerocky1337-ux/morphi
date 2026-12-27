"""Nora RAG — локальный поиск по документам (ChromaDB + SentenceTransformers)."""

import logging
from pathlib import Path

from core.nora_storage_safe import ensure_dir

log = logging.getLogger(__name__)

DOCS_DIR = Path("rag_docs")
INDEX_FILE = "rag_index.json"

try:
    from sentence_transformers import SentenceTransformer
    import chromadb
    _RAG_AVAILABLE = True
except ImportError:
    _RAG_AVAILABLE = False
    # Предупреждение не здесь: раньше оно печаталось при КАЖДОМ импорте
    # любого модуля Норы. Теперь — только при создании RAGEngine.


class RAGEngine:
    def __init__(self):
        self.available = _RAG_AVAILABLE
        self.collection = None
        self.documents = []
        self._init()

    def _init(self):
        if not self.available:
            log.info("RAG отключён: pip install chromadb sentence-transformers")
            return
        try:
            ensure_dir(DOCS_DIR)
            client = chromadb.PersistentClient(path=str(DOCS_DIR / "chroma"))
            self.collection = client.get_or_create_collection("nora_docs")
            self.encoder = SentenceTransformer('all-MiniLM-L6-v2')
            log.info("RAG: загружен")
        except Exception as exc:
            log.warning("RAG init: %s", exc)
            self.available = False

    def add(self, text: str, source: str = "manual"):
        if not self.available or not self.collection:
            return
        try:
            self.collection.add(
                documents=[text],
                metadatas=[{"source": source}],
                ids=[f"doc-{abs(hash(text))}"]
            )
            self.documents.append({"text": text, "source": source})
            log.info("RAG: добавлен документ %s", text[:50])
        except Exception as exc:
            log.warning("RAG add: %s", exc)

    def search(self, query: str, top_k: int = 3) -> list[dict]:
        if not self.available or not self.collection:
            return []
        try:
            results = self.collection.query(query_texts=[query], n_results=top_k)
            out = []
            if results["documents"]:
                for i, doc in enumerate(results["documents"][0]):
                    meta = results["metadatas"][0][i] if results["metadatas"] else {}
                    out.append({"text": doc, "source": meta.get("source", "?")})
            return out
        except Exception as exc:
            log.warning("RAG search: %s", exc)
            return []

    def search_response(self, query: str) -> str:
        results = self.search(query)
        if not results:
            return "Ничего не нашёл в документах."
        lines = ["Нашёл в документах:"]
        for r in results:
            lines.append(f"  • {r['text'][:200]}")
        return "\n".join(lines)

    def index_directory(self, directory: str = None):
        dir_path = Path(directory or DOCS_DIR)
        if not dir_path.exists():
            return
        for f in dir_path.glob("*.txt"):
            text = f.read_text(encoding="utf-8", errors="replace")
            self.add(text, source=f.name)
        for f in dir_path.glob("*.md"):
            text = f.read_text(encoding="utf-8", errors="replace")
            self.add(text, source=f.name)
        log.info("RAG: проиндексировано %d файлов", len(list(dir_path.glob("*"))))
