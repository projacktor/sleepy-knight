package main

import "strings"

// Supported locale ids. The client, Godot and the server all normalise to
// exactly these three strings; anything else is served English.
const (
	localeEN     = "en"
	localeRU     = "ru"
	localeZHHans = "zh-Hans"
)

// englishOnlyRule is today's instruction in every persona. A request without
// locale keeps it verbatim; the other locales replace it with their language
// rule.
const englishOnlyRule = "Reply in English only, printable ASCII only, no emoji."

// normalizeLocale maps a client-supplied locale id to one of the three
// supported ids. "zh", "zh-CN", "zh-SG", "zh-Hans-*" and "zh_hans" (any case)
// become Simplified Chinese; "en" and "ru" pass through; missing, empty and
// unknown values fall back to English so a request without locale keeps
// today's behaviour.
func normalizeLocale(raw string) string {
	v := strings.ToLower(strings.TrimSpace(raw))
	switch {
	case v == "ru":
		return localeRU
	case v == "zh", v == "zh-cn", v == "zh-sg", v == "zh-hans", v == "zh_hans":
		return localeZHHans
	case strings.HasPrefix(v, "zh-hans-"):
		return localeZHHans
	default:
		return localeEN
	}
}

// requestLocaleField reads the optional "locale" field from a decoded JSON
// body and reports whether the client sent the field at all. Unknown fields
// and non-string locales do not break decoding; a present but unusable value
// normalises to English.
func requestLocaleField(body any) (locale string, present bool) {
	obj, _ := body.(map[string]any)
	if obj == nil {
		return localeEN, false
	}
	raw, ok := obj["locale"]
	if !ok || raw == nil {
		// An explicit null is the same as omitting the field.
		return localeEN, false
	}
	s, _ := raw.(string)
	return normalizeLocale(s), true
}

// requestLocale returns just the effective locale used for prompts.
func requestLocale(body any) string {
	locale, _ := requestLocaleField(body)
	return locale
}

// choose returns the variant for locale. English is always first so the
// default path stays byte-identical.
func choose(locale, en, ru, zh string) string {
	switch locale {
	case localeRU:
		return ru
	case localeZHHans:
		return zh
	default:
		return en
	}
}

// --- Player-facing server text -------------------------------------------------

func oracleUnavailableMessage(locale string) string {
	return choose(locale,
		"The oracle is unavailable.",
		"Оракул недоступен.",
		"神谕暂时不可用。")
}

func turnsArrayMessage(locale string) string {
	return choose(locale,
		"turns must be an array of at most 16 entries",
		"turns должен быть массивом не более чем из 16 элементов",
		"turns 必须是最多包含 16 项的数组")
}

func turnShapeMessage(locale string) string {
	return choose(locale,
		"each turn needs a role and non-empty text",
		"в каждом сообщении нужны роль и непустой текст",
		"每条消息都需要角色和非空文本")
}

func bodyObjectMessage(locale string) string {
	return choose(locale,
		"request body must be a JSON object",
		"тело запроса должно быть JSON-объектом",
		"请求正文必须是 JSON 对象")
}

func malformedJSONMessage(locale string) string {
	return choose(locale,
		"Malformed request JSON.",
		"Некорректный JSON запроса.",
		"请求 JSON 格式错误。")
}

func unsupportedRegionMessage(locale string) string {
	return choose(locale,
		"Unsupported Mi Fitness region.",
		"Неподдерживаемый регион Mi Fitness.",
		"不支持的小米运动区域。")
}

func sessionRequiredMessage(locale string) string {
	return choose(locale,
		"Mi Fitness session is required.",
		"Требуется сессия Mi Fitness.",
		"需要小米运动会话。")
}

func sessionExpiredMessage(locale string) string {
	return choose(locale,
		"Mi Fitness session expired. Please reconnect your Xiaomi account.",
		"Сессия Mi Fitness истекла. Подключите аккаунт Xiaomi заново.",
		"小米运动会话已过期，请重新连接小米账号。")
}

func fetchSleepMessage(locale string) string {
	return choose(locale,
		"Could not retrieve sleep data from Xiaomi.",
		"Не удалось получить данные сна из Xiaomi.",
		"无法从小米获取睡眠数据。")
}

func defaultReadingMessageFor(locale string) string {
	return choose(locale,
		defaultReadingMessage,
		"Угли сказали своё. Это окно прочитано из твоей собственной истории.",
		"余烬已经开口。这个时辰是从你自己的故事里读出来的。")
}

func defaultReadingReasonFor(locale string) string {
	return choose(locale,
		defaultReadingReason,
		"Оно следует ритму дней, о которых ты рассказал, с надёжной опорой на утро.",
		"它顺着你讲述的日子的节奏，以稳定的清晨为锚。")
}

func sleepPlanNoDataMessage(locale string) string {
	return choose(locale,
		"The crystal shows no nights recorded yet, traveler. Wear your band to sleep for a few nights, and the stars will have something to read.",
		"Кристалл пока не видит записанных ночей, странник. Поноси браслет несколько ночей во сне, и звёздам будет что прочесть.",
		"水晶还没有记录下任何一个夜晚，旅人。戴着你的手环睡上几晚，星辰就会有话可说了。")
}
