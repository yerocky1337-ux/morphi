/// Сервисы ИИ — тот же набор, что в Nora Desktop для macOS (AIProviders.swift).
export interface Preset {
  id: string;
  title: string;
  url: string;
  model: string;
  /// Заголовок ключа: «Bearer» (почти все) или «Api-Key» (Яндекс); у Claude — свой x-api-key.
  scheme: string;
  needsKey: boolean;
  keyHint: string;
  keysPage: string;
  models?: string[];
}

export const presets: Preset[] = [
  { id: "claude", title: "Claude (Anthropic)", url: "https://api.anthropic.com/v1", model: "claude-opus-5-5",
    scheme: "x-api-key", needsKey: true, keyHint: "sk-ant-…", keysPage: "https://platform.claude.com/",
    models: ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"] },
  { id: "openai", title: "OpenAI", url: "https://api.openai.com/v1", model: "gpt-5",
    scheme: "Bearer", needsKey: true, keyHint: "sk-…", keysPage: "https://platform.openai.com/api-keys" },
  { id: "gemini", title: "Google Gemini", url: "https://generativelanguage.googleapis.com/v1beta/openai",
    model: "gemini-flash-latest", scheme: "Bearer", needsKey: true, keyHint: "AIza…",
    keysPage: "https://aistudio.google.com/apikey" },
  { id: "deepseek", title: "DeepSeek", url: "https://api.deepseek.com/v1", model: "deepseek-chat",
    scheme: "Bearer", needsKey: true, keyHint: "sk-…", keysPage: "https://platform.deepseek.com/api_keys" },
  { id: "openrouter", title: "OpenRouter", url: "https://openrouter.ai/api/v1", model: "openai/gpt-5",
    scheme: "Bearer", needsKey: true, keyHint: "sk-or-…", keysPage: "https://openrouter.ai/keys" },
  { id: "groq", title: "Groq", url: "https://api.groq.com/openai/v1", model: "llama-3.3-70b-versatile",
    scheme: "Bearer", needsKey: true, keyHint: "gsk_…", keysPage: "https://console.groq.com/keys" },
  { id: "mistral", title: "Mistral", url: "https://api.mistral.ai/v1", model: "mistral-large-latest",
    scheme: "Bearer", needsKey: true, keyHint: "ключ Mistral", keysPage: "https://console.mistral.ai/api-keys" },
  { id: "yandex", title: "YandexGPT", url: "https://llm.api.cloud.yandex.net/v1",
    model: "gpt://<ID каталога>/yandexgpt/latest", scheme: "Api-Key", needsKey: true,
    keyHint: "API-ключ Yandex Cloud", keysPage: "https://console.yandex.cloud/" },
  { id: "ollama", title: "Ollama (локально)", url: "http://localhost:11434/v1", model: "llama3.1",
    scheme: "Bearer", needsKey: false, keyHint: "ключ не нужен", keysPage: "https://ollama.com/download" },
  { id: "custom", title: "Своё OpenAI-совместимое API", url: "https://", model: "",
    scheme: "Bearer", needsKey: false, keyHint: "ключ, если нужен", keysPage: "" },
];

export function presetById(id: string): Preset {
  return presets.find((p) => p.id === id) ?? presets[presets.length - 1];
}

/// Запись в списке моделей: сервис, адрес и модель. Ключ — общий для сервиса.
export interface Provider {
  id: string;
  baseURL: string;
  model: string;
}

export interface ChatMessage {
  role: "user" | "assistant";
  content: string;
}

export interface ChatRequest {
  id: string;
  provider: Provider;
  system: string;
  messages: ChatMessage[];
}

export type ChatResult = { text: string; error?: undefined } | { error: string; text?: undefined };
