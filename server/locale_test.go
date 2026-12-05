package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestNormalizeLocale(t *testing.T) {
	tests := []struct {
		raw  string
		want string
	}{
		{"en", localeEN},
		{"EN", localeEN},
		{" en ", localeEN},
		{"ru", localeRU},
		{"RU", localeRU},
		{"ru-RU", localeEN}, // anything outside the contract falls back to en
		{"zh", localeZHHans},
		{"ZH", localeZHHans},
		{"zh-CN", localeZHHans},
		{"zh-cn", localeZHHans},
		{"zh-SG", localeZHHans},
		{"zh-Hans", localeZHHans},
		{"ZH-HANS", localeZHHans},
		{"zh-Hans-CN", localeZHHans},
		{"zh-hans-sg", localeZHHans},
		{"zh_hans", localeZHHans},
		{"ZH_HANS", localeZHHans},
		{"zh-Hant", localeEN},
		{"zh-TW", localeEN},
		{"", localeEN},
		{"fr", localeEN},
	}
	for _, tt := range tests {
		t.Run(tt.raw, func(t *testing.T) {
			if got := normalizeLocale(tt.raw); got != tt.want {
				t.Fatalf("normalizeLocale(%q) = %q, want %q", tt.raw, got, tt.want)
			}
		})
	}
}

func TestRequestLocaleField(t *testing.T) {
	tests := []struct {
		name        string
		body        any
		wantLocale  string
		wantPresent bool
	}{
		{"missing body", nil, localeEN, false},
		{"no locale field", map[string]any{"turns": []any{}}, localeEN, false},
		{"null locale", map[string]any{"locale": nil}, localeEN, false},
		{"ru", map[string]any{"locale": "ru"}, localeRU, true},
		{"zh variant", map[string]any{"locale": "zh-SG"}, localeZHHans, true},
		{"empty string", map[string]any{"locale": ""}, localeEN, true},
		{"unknown value", map[string]any{"locale": "fr"}, localeEN, true},
		{"non-string", map[string]any{"locale": 42}, localeEN, true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			locale, present := requestLocaleField(tt.body)
			if locale != tt.wantLocale || present != tt.wantPresent {
				t.Fatalf("requestLocaleField() = (%q, %t), want (%q, %t)",
					locale, present, tt.wantLocale, tt.wantPresent)
			}
		})
	}
}

func TestEnglishPromptsAreByteIdentical(t *testing.T) {
	if got := oracleSystemPrompt(normalizeLocale("")); got != OracleSystemPrompt {
		t.Fatal("oracle prompt changed for a request without locale")
	}
	if got := oracleSystemPrompt(localeEN); got != OracleSystemPrompt {
		t.Fatal("oracle prompt changed for en")
	}
	if got := morningSystemPrompt(localeEN); got != MorningOracleSystemPrompt {
		t.Fatal("morning prompt changed for en")
	}
	if got := sleepPlanSystemPrompt(localeEN); got != SleepPlanSystemPrompt {
		t.Fatal("sleep plan prompt changed for en")
	}
}

func TestPromptsCarryLocaleInstruction(t *testing.T) {
	tests := []struct {
		name            string
		prompt          string
		want            string
		forbidASCIIOnly bool
	}{
		{
			name:            "oracle ru",
			prompt:          oracleSystemPrompt(localeRU),
			want:            `Reply in Russian only, no emoji. Write the message, suggestions and reason in natural Russian; keep bedTime and wakeTime as ASCII 24-hour clock strings such as "23:30".`,
			forbidASCIIOnly: true,
		},
		{
			name:            "oracle zh-Hans",
			prompt:          oracleSystemPrompt(localeZHHans),
			want:            `Reply in Simplified Chinese (简体中文) only — never Traditional Chinese — and no emoji. Write the message, suggestions and reason in natural Simplified Chinese with Chinese punctuation; keep bedTime and wakeTime as ASCII 24-hour clock strings such as "23:30".`,
			forbidASCIIOnly: true,
		},
		{
			name:            "morning ru",
			prompt:          morningSystemPrompt(localeRU),
			want:            "Reply in Russian only, no emoji. Write the message and suggestions in natural Russian.",
			forbidASCIIOnly: true,
		},
		{
			name:            "morning zh-Hans",
			prompt:          morningSystemPrompt(localeZHHans),
			want:            "Reply in Simplified Chinese (简体中文) only — never Traditional Chinese — and no emoji. Write the message and suggestions in natural Simplified Chinese with Chinese punctuation.",
			forbidASCIIOnly: true,
		},
		{
			name:            "sleep plan ru",
			prompt:          sleepPlanSystemPrompt(localeRU),
			want:            `Reply in Russian only, no emoji. Write lumaMessage, ritualSteps and reason in natural Russian; keep bedTime and wakeTime as ASCII 24-hour clock strings such as "23:30".`,
			forbidASCIIOnly: true,
		},
		{
			name:            "sleep plan zh-Hans",
			prompt:          sleepPlanSystemPrompt(localeZHHans),
			want:            `Reply in Simplified Chinese (简体中文) only — never Traditional Chinese — and no emoji. Write lumaMessage, ritualSteps and reason in natural Simplified Chinese with Chinese punctuation; keep bedTime and wakeTime as ASCII 24-hour clock strings such as "23:30".`,
			forbidASCIIOnly: true,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if !strings.Contains(tt.prompt, tt.want) {
				t.Fatalf("prompt does not contain the locale instruction %q", tt.want)
			}
			if tt.forbidASCIIOnly && strings.Contains(strings.ToLower(tt.prompt), "printable ascii only") {
				t.Fatal("prompt still demands printable ASCII only")
			}
		})
	}
}

func TestSanitizeTextPreservesUnicodeAndDropsControls(t *testing.T) {
	input := "你好， Луна, ё!?\x00\x01\x07\r\n第二行\x1b"
	want := "你好， Луна, ё!?\n第二行"
	got, ok := sanitizeText(input, 400)
	if !ok {
		t.Fatal("sanitizeText rejected a non-empty string")
	}
	if got != want {
		t.Fatalf("sanitizeText() = %q, want %q", got, want)
	}
}

func TestSanitizeTextNormalizesLineEndings(t *testing.T) {
	got, ok := sanitizeText("a\r\nb\rc\nd", 100)
	if !ok || got != "a\nb\nc\nd" {
		t.Fatalf("sanitizeText() = %q, %t; want %q", got, ok, "a\nb\nc\nd")
	}
}

func TestSanitizeTextTabBecomesSpace(t *testing.T) {
	got, ok := sanitizeText("a\tb", 100)
	if !ok || got != "a b" {
		t.Fatalf("sanitizeText() = %q, %t; want %q", got, ok, "a b")
	}
}

func TestSanitizeTextCapsByRunes(t *testing.T) {
	if got, _ := sanitizeText("你好世界", 2); got != "你好" {
		t.Fatalf("Chinese cap = %q, want %q", got, "你好")
	}
	if got, _ := sanitizeText("ёжик", 3); got != "ёжи" {
		t.Fatalf("Cyrillic cap = %q, want %q", got, "ёжи")
	}
}

func TestSanitizeTextRejectsNonStringAndEmpty(t *testing.T) {
	if _, ok := sanitizeText(42, 10); ok {
		t.Fatal("non-string should be rejected")
	}
	if _, ok := sanitizeText(" \x00\t ", 10); ok {
		t.Fatal("control-only text should be rejected")
	}
}

func TestOracleLocaleReachesPromptAndResponse(t *testing.T) {
	tests := []struct {
		name        string
		body        map[string]any
		wantSystem  string
		wantLocale  string
		wantPresent bool
	}{
		{"no locale", map[string]any{"turns": []any{}}, OracleSystemPrompt, "", false},
		{"en", map[string]any{"turns": []any{}, "locale": "en"}, OracleSystemPrompt, localeEN, true},
		{"ru", map[string]any{"turns": []any{}, "locale": "ru"}, oracleSystemPrompt(localeRU), localeRU, true},
		{"zh-CN", map[string]any{"turns": []any{}, "locale": "zh-CN"}, oracleSystemPrompt(localeZHHans), localeZHHans, true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			provider := providerWith(questionReply())
			response, err := buildOracleResponse(context.Background(), tt.body, factoryFor(provider))
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if got := provider.calls[0].System; got != tt.wantSystem {
				t.Fatalf("system prompt is not the %s prompt", tt.name)
			}
			if response.Locale != tt.wantLocale {
				t.Fatalf("response locale = %q, want %q", response.Locale, tt.wantLocale)
			}
			wire, _ := json.Marshal(response)
			hasField := strings.Contains(string(wire), `"locale"`)
			if hasField != tt.wantPresent {
				t.Fatalf("wire %s carries locale field, want %t", wire, tt.wantPresent)
			}
		})
	}
}

func postMorning(t *testing.T, server *Server, body string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(http.MethodPost, "/api/morning-oracle", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	recorder := httptest.NewRecorder()
	server.ServeHTTP(recorder, req)
	return recorder
}

func TestMorningLocaleReachesPromptAndResponse(t *testing.T) {
	tests := []struct {
		name        string
		body        string
		wantSystem  string
		wantLocale  string
		wantPresent bool
	}{
		{"no locale", `{"turns":[]}`, MorningOracleSystemPrompt, "", false},
		{"ru", `{"turns":[],"locale":"ru"}`, morningSystemPrompt(localeRU), localeRU, true},
		{"zh", `{"turns":[],"locale":"zh"}`, morningSystemPrompt(localeZHHans), localeZHHans, true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			provider := providerWith(questionReply())
			server := newTestServer(provider)
			resp := postMorning(t, server, tt.body)
			if resp.Code != http.StatusOK {
				t.Fatalf("status = %d, body = %s", resp.Code, resp.Body.String())
			}
			if got := provider.calls[0].System; got != tt.wantSystem {
				t.Fatalf("system prompt is not the %s prompt", tt.name)
			}
			var body OracleResponse
			if err := json.Unmarshal(resp.Body.Bytes(), &body); err != nil {
				t.Fatalf("response JSON: %v", err)
			}
			if body.Locale != tt.wantLocale {
				t.Fatalf("response locale = %q, want %q", body.Locale, tt.wantLocale)
			}
			hasField := strings.Contains(resp.Body.String(), `"locale"`)
			if hasField != tt.wantPresent {
				t.Fatalf("response %s carries locale field, want %t", resp.Body.String(), tt.wantPresent)
			}
		})
	}
}

func TestSleepPlanLocaleReachesPromptAndResponse(t *testing.T) {
	tests := []struct {
		name        string
		localeJSON  string
		wantSystem  string
		wantUser    string
		wantLocale  string
		wantPresent bool
	}{
		{"no locale", "", SleepPlanSystemPrompt, "Here are my sleep statistics", "", false},
		{"en", `,"locale":"en"`, SleepPlanSystemPrompt, "Here are my sleep statistics", localeEN, true},
		{"ru", `,"locale":"ru"`, sleepPlanSystemPrompt(localeRU), "Вот статистика моего сна", localeRU, true},
		{"zh-CN", `,"locale":"zh-CN"`, sleepPlanSystemPrompt(localeZHHans), "这是我过去 30 天的睡眠统计", localeZHHans, true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			fakeClient := &fakeSleepPlanClient{sessions: makeSessions(20)}
			provider := &fakeSleepPlanProvider{response: validLLMResponse()}
			server := sleepPlanTestServer(fakeClient, provider)

			resp := postSleepPlan(t, server,
				`{"mifitSession":{"security":"dGVzdA==","cookies":"token=abc"},"region":"de"`+tt.localeJSON+`}`)
			if resp.Code != http.StatusOK {
				t.Fatalf("status = %d, body = %s", resp.Code, resp.Body.String())
			}
			if len(provider.calls) != 1 {
				t.Fatalf("provider calls = %d, want 1", len(provider.calls))
			}
			if got := provider.calls[0].System; got != tt.wantSystem {
				t.Fatalf("system prompt is not the %s prompt", tt.name)
			}
			if got := provider.calls[0].Messages[0].Content; !strings.Contains(got, tt.wantUser) {
				t.Fatalf("user prompt %q does not contain %q", got, tt.wantUser)
			}
			var body sleepPlanResponse
			if err := json.Unmarshal(resp.Body.Bytes(), &body); err != nil {
				t.Fatalf("response JSON: %v", err)
			}
			if body.Locale != tt.wantLocale {
				t.Fatalf("response locale = %q, want %q", body.Locale, tt.wantLocale)
			}
			hasField := strings.Contains(resp.Body.String(), `"locale"`)
			if hasField != tt.wantPresent {
				t.Fatalf("response %s carries locale field, want %t", resp.Body.String(), tt.wantPresent)
			}
		})
	}
}

// A plan generated for one language must never be returned for another. The
// server has no plan cache, so this pins the behaviour the future client-side
// cache has to preserve when it is keyed by locale.
func TestSleepPlanNotReusedAcrossLocales(t *testing.T) {
	fakeClient := &fakeSleepPlanClient{sessions: makeSessions(20)}
	provider := &fakeSleepPlanProvider{response: validLLMResponse()}
	server := sleepPlanTestServer(fakeClient, provider)

	ru := postSleepPlan(t, server,
		`{"mifitSession":{"security":"dGVzdA==","cookies":"token=abc"},"region":"de","locale":"ru"}`)
	zh := postSleepPlan(t, server,
		`{"mifitSession":{"security":"dGVzdA==","cookies":"token=abc"},"region":"de","locale":"zh-Hans"}`)
	if ru.Code != http.StatusOK || zh.Code != http.StatusOK {
		t.Fatalf("statuses = %d and %d, want 200", ru.Code, zh.Code)
	}
	if len(provider.calls) != 2 {
		t.Fatalf("provider calls = %d, want 2 (no cross-locale reuse)", len(provider.calls))
	}
	if provider.calls[0].System != sleepPlanSystemPrompt(localeRU) {
		t.Fatal("first plan did not use the Russian prompt")
	}
	if provider.calls[1].System != sleepPlanSystemPrompt(localeZHHans) {
		t.Fatal("second plan did not use the Chinese prompt")
	}
}

func TestLocalizedCannedReplies(t *testing.T) {
	tests := []struct {
		locale      string
		wantMessage string
		wantReason  string
	}{
		{localeRU, defaultReadingMessageFor(localeRU), defaultReadingReasonFor(localeRU)},
		{localeZHHans, defaultReadingMessageFor(localeZHHans), defaultReadingReasonFor(localeZHHans)},
	}
	for _, tt := range tests {
		t.Run(tt.locale, func(t *testing.T) {
			provider := providerWith(map[string]any{
				"message":     "Sleep at 23:00 and rise at 07:00.",
				"suggestions": []any{},
				"bedTime":     "23:00", "wakeTime": "07:00",
				"reason": "Eight hours guards your 9am mornings.",
			})
			body := bodyWithTurns(conversation)
			body["locale"] = tt.locale
			response, err := buildOracleResponse(context.Background(), body, factoryFor(provider))
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if response.Reply.Message != tt.wantMessage {
				t.Fatalf("message = %q, want %q", response.Reply.Message, tt.wantMessage)
			}
			rec := response.Reply.Recommendation
			if rec == nil {
				t.Fatal("expected a recommendation")
			}
			if rec.Reason != tt.wantReason {
				t.Fatalf("reason = %q, want %q", rec.Reason, tt.wantReason)
			}
		})
	}
}

func TestSleepPlanNoDataLocalized(t *testing.T) {
	tests := []struct {
		locale string
		want   string
	}{
		{localeRU, sleepPlanNoDataMessage(localeRU)},
		{localeZHHans, sleepPlanNoDataMessage(localeZHHans)},
	}
	for _, tt := range tests {
		t.Run(tt.locale, func(t *testing.T) {
			fakeClient := &fakeSleepPlanClient{sessions: nil}
			provider := &fakeSleepPlanProvider{response: validLLMResponse()}
			server := sleepPlanTestServer(fakeClient, provider)
			resp := postSleepPlan(t, server,
				`{"mifitSession":{"security":"dGVzdA==","cookies":"token=abc"},"region":"de","locale":"`+tt.locale+`"}`)
			if resp.Code != http.StatusOK {
				t.Fatalf("status = %d, body = %s", resp.Code, resp.Body.String())
			}
			var body sleepPlanResponse
			if err := json.Unmarshal(resp.Body.Bytes(), &body); err != nil {
				t.Fatalf("response JSON: %v", err)
			}
			if body.Status != "no_data" {
				t.Fatalf("status = %q, want no_data", body.Status)
			}
			if body.LumaMessage != tt.want {
				t.Fatalf("lumaMessage = %q, want %q", body.LumaMessage, tt.want)
			}
			if body.Locale != tt.locale {
				t.Fatalf("response locale = %q, want %q", body.Locale, tt.locale)
			}
		})
	}
}

func TestUnknownRequestFieldsIgnored(t *testing.T) {
	oracleResp := postOracle(t, newTestServer(providerWith(questionReply())), "",
		`{"turns":[],"futureField":{"nested":1}}`)
	if oracleResp.Code != http.StatusOK {
		t.Fatalf("oracle status = %d, body = %s", oracleResp.Code, oracleResp.Body.String())
	}
	if strings.Contains(oracleResp.Body.String(), `"locale"`) {
		t.Fatal("unknown field must not add a locale echo")
	}

	morningResp := postMorning(t, newTestServer(providerWith(questionReply())),
		`{"turns":[],"futureField":[1,2,3]}`)
	if morningResp.Code != http.StatusOK {
		t.Fatalf("morning status = %d, body = %s", morningResp.Code, morningResp.Body.String())
	}

	sleepResp := postSleepPlan(t, sleepPlanTestServer(
		&fakeSleepPlanClient{sessions: makeSessions(5)},
		&fakeSleepPlanProvider{response: validLLMResponse()},
	), `{"mifitSession":{"security":"dGVzdA==","cookies":"token=abc"},"region":"de","futureField":true}`)
	if sleepResp.Code != http.StatusOK {
		t.Fatalf("sleep-plan status = %d, body = %s", sleepResp.Code, sleepResp.Body.String())
	}
}

func TestLocalizedValidationErrors(t *testing.T) {
	server := newTestServer(providerWith(questionReply()))
	resp := postOracle(t, server, "", `{"turns":"nope","locale":"ru"}`)
	if resp.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400", resp.Code)
	}
	var oracleErr errorResponse
	if err := json.Unmarshal(resp.Body.Bytes(), &oracleErr); err != nil {
		t.Fatalf("400 body is not JSON: %v", err)
	}
	if oracleErr.Error != turnsArrayMessage(localeRU) {
		t.Fatalf("error = %q, want %q", oracleErr.Error, turnsArrayMessage(localeRU))
	}

	sleepServer := sleepPlanTestServer(&fakeSleepPlanClient{sessions: makeSessions(5)},
		&fakeSleepPlanProvider{response: validLLMResponse()})
	sleepResp := postSleepPlan(t, sleepServer,
		`{"mifitSession":{"security":"dGVzdA==","cookies":"token=abc"},"region":"mars","locale":"zh-Hans"}`)
	if sleepResp.Code != http.StatusBadRequest {
		t.Fatalf("sleep-plan status = %d, want 400", sleepResp.Code)
	}
	var sleepErr errorResponse
	if err := json.Unmarshal(sleepResp.Body.Bytes(), &sleepErr); err != nil {
		t.Fatalf("400 body is not JSON: %v", err)
	}
	if sleepErr.Error != unsupportedRegionMessage(localeZHHans) {
		t.Fatalf("error = %q, want %q", sleepErr.Error, unsupportedRegionMessage(localeZHHans))
	}
}
