import { describe, expect, it } from "vitest";
import {
  formatMessage,
  MessageFormatError,
  messageArgumentNames,
  parseMessage,
} from "@/lib/i18n/format-message";

const AR =
  "{n, plural, =0 {لا أسهم} one {سهم واحد} two {سهمان} few {# أسهم} many {# سهمًا} other {# سهم}}";
const EN = "{n, plural, =0 {no shares} one {# share} other {# shares}}";

describe("formatMessage", () => {
  it("substitutes simple arguments", () => {
    expect(formatMessage("Hello {name}", { name: "Sara" })).toBe("Hello Sara");
    expect(formatMessage("مرحبًا {name}", { name: "سارة" }, "ar")).toBe("مرحبًا سارة");
  });

  it("leaves missing arguments visible", () => {
    expect(formatMessage("Hi {name}")).toBe("Hi {name}");
  });

  it.each([
    [0, "لا أسهم"],
    [1, "سهم واحد"],
    [2, "سهمان"],
    [3, "3 أسهم"],
    [11, "11 سهمًا"],
    [100, "100 سهم"],
    [101, "101 سهم"],
  ])("Arabic plural %i covers CLDR categories", (n, expected) => {
    expect(formatMessage(AR, { n }, "ar")).toBe(expected);
  });

  it("uses CLDR zero category when no =0 exists", () => {
    const t = "{n, plural, zero {صفر} one {واحد} other {#}}";
    expect(formatMessage(t, { n: 0 }, "ar")).toBe("صفر");
  });

  it.each([
    [0, "no shares"],
    [1, "1 share"],
    [2, "2 shares"],
    [1000, "1,000 shares"],
  ])("English plural %i", (n, expected) => {
    expect(formatMessage(EN, { n }, "en")).toBe(expected);
  });

  it("always renders Latin digits for Arabic", () => {
    const out = formatMessage("{n, plural, other {# وحدة}} — {x}", { n: 1234, x: 56 }, "ar");
    expect(out).not.toMatch(/[٠-٩۰-۹]/);
    expect(out).toContain("1");
    expect(out).toContain("56");
  });

  it("supports select with fallback to other", () => {
    const t = "{side, select, buy {شراء} sell {بيع} other {غير معروف}}";
    expect(formatMessage(t, { side: "buy" }, "ar")).toBe("شراء");
    expect(formatMessage(t, { side: "x" }, "ar")).toBe("غير معروف");
  });

  it("supports nested select inside plural", () => {
    const t = "{n, plural, one {# {k, select, a {A} other {B}}} other {# items}}";
    expect(formatMessage(t, { n: 1, k: "a" })).toBe("1 A");
    expect(formatMessage(t, { n: 5, k: "a" })).toBe("5 items");
  });

  it("handles apostrophe escaping and literal apostrophes", () => {
    expect(formatMessage("Don't use '{braces}'")).toBe("Don't use {braces}");
    expect(formatMessage("It''s")).toBe("It's");
    expect(formatMessage("# is literal outside plural")).toBe("# is literal outside plural");
  });

  it.each([
    "Hello {name",
    "Hello }",
    "{n, plural, one {x}}",
    "{n, plural, lots {x} other {y}}",
    "{n, number}",
    "{n, plural, other {x}",
    "{1bad}",
  ])("returns malformed template unchanged: %s", (t) => {
    expect(formatMessage(t, { n: 1, name: "x" })).toBe(t);
    expect(() => parseMessage(t)).toThrow(MessageFormatError);
  });

  it("caches parsed templates", () => {
    expect(parseMessage(EN)).toBe(parseMessage(EN));
  });

  it("lists argument names", () => {
    expect(messageArgumentNames("{b} {a, select, x {{c}} other {}}")).toEqual(["a", "b", "c"]);
  });
});
