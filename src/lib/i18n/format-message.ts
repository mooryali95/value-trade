/**
 * Minimal, dependency-free ICU MessageFormat subset.
 *
 * Supported syntax:
 *   - `{name}`                                 simple argument
 *   - `{n, plural, =0 {…} one {…} other {…}}`  CLDR plural categories + exact `=N`
 *   - `#` inside a plural branch               the formatted number
 *   - `{v, select, a {…} other {…}}`           select
 *   - `'{'`, `'}'`, `'#'`, `''`                apostrophe escaping (ICU style);
 *     a lone apostrophe elsewhere is literal (e.g. "don't").
 *
 * Numbers always use Latin digits (Arabic uses `ar-u-nu-latn`).
 * Parsed templates are cached per template string.
 *
 * `parseMessage` throws `MessageFormatError` on malformed templates (used by
 * the parity test). `formatMessage` never throws: on a malformed template it
 * returns the raw template unchanged.
 */

export type MessageParams = Record<string, string | number | null | undefined>;

type Node =
  | { type: "text"; value: string }
  | { type: "arg"; name: string }
  | { type: "pound" }
  | { type: "plural"; name: string; options: Record<string, Node[]> }
  | { type: "select"; name: string; options: Record<string, Node[]> };

export class MessageFormatError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "MessageFormatError";
  }
}

const PLURAL_KEY = /^(=\d+|zero|one|two|few|many|other)$/;
const NAME = /^[A-Za-z_][A-Za-z0-9_]*$/;

class Parser {
  private i = 0;
  private readonly src: string;
  constructor(src: string) {
    this.src = src;
  }

  parse(): Node[] {
    const nodes = this.nodes(false, 0);
    if (this.i < this.src.length) throw this.err("unexpected '}'");
    return nodes;
  }

  private err(msg: string): MessageFormatError {
    return new MessageFormatError(`${msg} at ${this.i} in "${this.src}"`);
  }

  private nodes(inPlural: boolean, depth: number): Node[] {
    const out: Node[] = [];
    let text = "";
    const flush = () => {
      if (text) out.push({ type: "text", value: text });
      text = "";
    };
    const s = this.src;
    while (this.i < s.length) {
      const c = s[this.i];
      if (c === "'") {
        const next = s[this.i + 1];
        if (next === "'") {
          text += "'";
          this.i += 2;
        } else if (next === "{" || next === "}" || (inPlural && next === "#")) {
          const end = s.indexOf("'", this.i + 1);
          if (end === -1) throw this.err("unterminated quote");
          text += s.slice(this.i + 1, end);
          this.i = end + 1;
        } else {
          text += "'";
          this.i++;
        }
      } else if (c === "{") {
        flush();
        out.push(this.argument(depth));
      } else if (c === "}") {
        if (depth === 0) throw this.err("unexpected '}'");
        break;
      } else if (c === "#" && inPlural) {
        flush();
        out.push({ type: "pound" });
        this.i++;
      } else {
        text += c;
        this.i++;
      }
    }
    flush();
    return out;
  }

  private ws() {
    while (this.i < this.src.length && /\s/.test(this.src[this.i])) this.i++;
  }

  private word(): string {
    this.ws();
    const start = this.i;
    while (this.i < this.src.length && !/[\s{},]/.test(this.src[this.i])) this.i++;
    return this.src.slice(start, this.i);
  }

  private expect(ch: string) {
    this.ws();
    if (this.src[this.i] !== ch) throw this.err(`expected '${ch}'`);
    this.i++;
  }

  private argument(depth: number): Node {
    this.i++; // '{'
    const name = this.word();
    if (!NAME.test(name)) throw this.err(`invalid argument name "${name}"`);
    this.ws();
    if (this.src[this.i] === "}") {
      this.i++;
      return { type: "arg", name };
    }
    this.expect(",");
    const kind = this.word();
    if (kind !== "plural" && kind !== "select") throw this.err(`unsupported type "${kind}"`);
    this.expect(",");
    const options: Record<string, Node[]> = {};
    for (;;) {
      this.ws();
      if (this.src[this.i] === "}") {
        this.i++;
        break;
      }
      if (this.i >= this.src.length) throw this.err("unterminated argument");
      const key = this.word();
      if (!key) throw this.err("expected option key");
      if (kind === "plural" && !PLURAL_KEY.test(key)) throw this.err(`invalid plural key "${key}"`);
      if (kind === "select" && !NAME.test(key)) throw this.err(`invalid select key "${key}"`);
      if (key in options) throw this.err(`duplicate option "${key}"`);
      this.expect("{");
      options[key] = this.nodes(kind === "plural", depth + 1);
      if (this.src[this.i] !== "}") throw this.err("unterminated option");
      this.i++;
    }
    if (!("other" in options)) throw this.err(`${kind} requires an "other" option`);
    return { type: kind, name, options };
  }
}

const astCache = new Map<string, Node[]>();
const AST_CACHE_MAX = 2000;

export function parseMessage(template: string): Node[] {
  const hit = astCache.get(template);
  if (hit) return hit;
  const ast = new Parser(template).parse();
  if (astCache.size >= AST_CACHE_MAX) astCache.clear();
  astCache.set(template, ast);
  return ast;
}

/** Arguments referenced by a template (for placeholder-parity checks). */
export function messageArgumentNames(template: string): string[] {
  const names = new Set<string>();
  const walk = (nodes: Node[]) => {
    for (const n of nodes) {
      if (n.type === "arg") names.add(n.name);
      else if (n.type === "plural" || n.type === "select") {
        names.add(n.name);
        Object.values(n.options).forEach(walk);
      }
    }
  };
  walk(parseMessage(template));
  return [...names].sort();
}

function intlLocale(locale: string): string {
  const base = locale.toLowerCase().startsWith("ar") ? "ar" : locale || "en";
  return `${base}-u-nu-latn`;
}

const numberFormats = new Map<string, Intl.NumberFormat>();
const pluralRules = new Map<string, Intl.PluralRules>();

function numberFormat(locale: string): Intl.NumberFormat {
  let f = numberFormats.get(locale);
  if (!f) {
    f = new Intl.NumberFormat(locale, { maximumFractionDigits: 20 });
    numberFormats.set(locale, f);
  }
  return f;
}

function plurals(locale: string): Intl.PluralRules {
  let r = pluralRules.get(locale);
  if (!r) {
    r = new Intl.PluralRules(locale);
    pluralRules.set(locale, r);
  }
  return r;
}

function render(nodes: Node[], params: MessageParams, locale: string, num: number | null): string {
  let out = "";
  for (const n of nodes) {
    switch (n.type) {
      case "text":
        out += n.value;
        break;
      case "pound":
        out += num === null ? "#" : numberFormat(locale).format(num);
        break;
      case "arg": {
        const v = params[n.name];
        if (v === undefined || v === null) out += `{${n.name}}`;
        else out += typeof v === "number" ? numberFormat(locale).format(v) : v;
        break;
      }
      case "plural": {
        const n0 = Number(params[n.name]);
        const value = Number.isFinite(n0) ? n0 : 0;
        const branch =
          n.options[`=${value}`] ?? n.options[plurals(locale).select(value)] ?? n.options.other;
        out += render(branch, params, locale, value);
        break;
      }
      case "select": {
        const key = String(params[n.name] ?? "");
        out += render(n.options[key] ?? n.options.other, params, locale, num);
        break;
      }
    }
  }
  return out;
}

/**
 * Format an ICU-subset template. Never throws; a malformed template is
 * returned unchanged. Missing simple arguments are left as `{name}`.
 */
export function formatMessage(template: string, params: MessageParams = {}, locale = "en"): string {
  let ast: Node[];
  try {
    ast = parseMessage(template);
  } catch {
    return template;
  }
  return render(ast, params, intlLocale(locale), null);
}
