import { presetById, type ChatMessage, type ChatRequest, type ChatResult } from "../shared/ai";

/// Запросы к ИИ идут из основного процесса: ключ не покидает его, и CORS не мешает.
const running = new Map<string, AbortController>();

export function cancelChat(requestId: string) {
  running.get(requestId)?.abort();
}

export async function chat(request: ChatRequest, key: string | null): Promise<ChatResult> {
  const preset = presetById(request.provider.id);
  if (preset.needsKey && !key) return { error: "Нет ключа для «" + preset.title + "». Добавьте его в Настройки → ИИ." };
  const controller = new AbortController();
  running.set(request.id, controller);
  const timeout = setTimeout(() => controller.abort(), 90_000);
  try {
    return preset.id === "claude"
      ? await claude(request, key!, controller.signal)
      : await openAICompatible(request, key, preset.scheme, controller.signal);
  } catch (error) {
    if (controller.signal.aborted) return { error: "Остановлено." };
    return { error: "Не получилось связаться с сервисом: " + (error as Error).message };
  } finally {
    clearTimeout(timeout);
    running.delete(request.id);
  }
}

async function claude(request: ChatRequest, key: string, signal: AbortSignal): Promise<ChatResult> {
  const base = request.provider.baseURL.replace(/\/+$/, "");
  const response = await fetch(base + "/messages", {
    method: "POST",
    signal,
    headers: { "content-type": "application/json", "x-api-key": key, "anthropic-version": "2023-06-01" },
    body: JSON.stringify({
      model: request.provider.model,
      max_tokens: 8000,
      system: request.system,
      messages: request.messages.map((m: ChatMessage) => ({ role: m.role, content: m.content })),
    }),
  });
  const json = (await response.json().catch(() => ({}))) as any;
  if (!response.ok) return { error: describe(response.status, json?.error?.message) };
  const text = (json.content ?? []).filter((b: any) => b.type === "text").map((b: any) => b.text).join("");
  if (!text && json.stop_reason === "max_tokens") return { error: "Ответ получился слишком длинным, спросите короче." };
  return { text: text || "(пустой ответ)" };
}

async function openAICompatible(request: ChatRequest, key: string | null, scheme: string,
                                signal: AbortSignal): Promise<ChatResult> {
  const base = request.provider.baseURL.replace(/\/+$/, "");
  if (!/^https?:\/\//.test(base)) return { error: "Адрес сервиса должен начинаться с https://" };
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (key) headers.authorization = scheme + " " + key;
  const response = await fetch(base + "/chat/completions", {
    method: "POST",
    signal,
    headers,
    body: JSON.stringify({
      model: request.provider.model,
      messages: [{ role: "system", content: request.system }, ...request.messages],
    }),
  });
  const json = (await response.json().catch(() => ({}))) as any;
  if (!response.ok) return { error: describe(response.status, json?.error?.message ?? json?.message) };
  const text = json.choices?.[0]?.message?.content;
  return { text: typeof text === "string" && text ? text : "(пустой ответ)" };
}

function describe(status: number, message?: string): string {
  const hint = status === 401 || status === 403 ? "ключ не подходит"
    : status === 404 ? "нет такой модели или адреса"
    : status === 429 ? "слишком много запросов или закончились средства"
    : status >= 500 ? "сервис временно не отвечает" : "ошибка запроса";
  return `Ошибка ${status}: ${hint}.` + (message ? " " + message : "");
}
