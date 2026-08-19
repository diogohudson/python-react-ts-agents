# jbe-30yr examples — i18n.md § plurals

### §1 — Provide plural keys with the `_one`/`_other` suffixes (`item_one`, `item_other`) and pass a numeric `count` to `t("key", { count })`; i18next appends the correct suffix automatically for the active locale.

**Simple — right**
<code>
t("cart.items", { count: 3 })
// translation.cart.items_one = "{{count}} item"
// translation.cart.items_other = "{{count}} items"
</code>

**Simple — wrong** — violates: "Provide plural keys with the `_one`/`_other` suffixes ... and pass a numeric `count`"
<code>
t("cart.items", { n: 3 })   // key must use the `count` option, not an arbitrary name
</code>
Why it fails: i18next only triggers plural resolution when the interpolation variable is literally named `count`. Passing `{ n: 3 }` looks up the exact key `cart.items` verbatim — there is no `_one`/`_other` suffix appended and no form selection, so the raw base string (or the `defaultValue`) renders regardless of the number.

**Complex — right**
<code>
// ui/src/features/warehouse/components/multi-draft-recovery-modal.tsx:198
import { useTranslation } from "react-i18next";

// ui/src/shared/i18n/locales/en-US/delivery.json:121-123
//   "itemsCount": "{{count}} items",
//   "itemsCount_one": "{{count}} item",
//   "itemsCount_other": "{{count}} items"
// ui/src/shared/i18n/locales/pt-BR/delivery.json:121-123
//   "itemsCount": "{{count}} itens",
//   "itemsCount_one": "{{count}} item",
//   "itemsCount_other": "{{count}} itens"

export function DraftCardContent({ draft }: { draft: DraftDelivery }) {
  const { t } = useTranslation();
  const itemCount = draft.items?.length ?? 0;

  return (
    <span>
      {t("delivery:multiDraft.itemsCount", {
        count: itemCount,
        defaultValue: `${itemCount} items`,
      })}
    </span>
  );
}
</code>

**Complex — wrong**
<code>
// ui/src/features/warehouse/components/multi-draft-recovery-modal.tsx (hypothetical edit)
import { useTranslation } from "react-i18next";

export function DraftCardContent({ draft }: { draft: DraftDelivery }) {
  const { t } = useTranslation();
  const itemCount = draft.items?.length ?? 0;

  return (
    <span>{itemCount > 1 ? t("delivery:multiDraft.items") : t("delivery:multiDraft.item")}</span>
  );
}
</code>
Why it fails: this keeps the count arithmetic in the component and invents two separate keys instead of letting i18next pick the suffix. It hardcodes the English assumption "1 = singular, anything else = plural", which is false for real target locales (compare the shipped `en-US`/`pt-BR`/`es-US`/`fr-FR` set where category counts differ from English), and it drops the numeric `count` so the visible number would have to be spliced back in separately. The correct call passes a single `count` and lets i18next append `_one`/`_other` per active locale.

### §2 — Rely on i18next's `Intl.PluralRules`-driven plural resolution — never write `count > 1 ? 'items' : 'item'` or any manual plural branch in JS, because the correct number of categories differs per language (English `one`/`other`; Arabic up to `_zero`/`_one`/`_two`/`_few`/`_many`/`_other`).

**Simple — right**
<code>
t("notification.unread", { count })
// notification.unread_one   = "You have {{count}} unread notification"
// notification.unread_other = "You have {{count}} unread notifications"
</code>

**Simple — wrong** — violates: "never write `count > 1 ? 'items' : 'item'` or any manual plural branch in JS"
<code>
const label = count > 1 ? "notifications" : "notification";
t(`activity.${label}`);
</code>
Why it fails: the branch is resolved in JavaScript against English rules and baked into the key name before i18next ever sees a number. A locale that distinguishes `_zero`/`_few`/`_many` (e.g. Polish `few` for 2-4, Arabic going up to `_many`) selects the wrong form — e.g. Arabic `2` should hit `_two`, not the English "plural" key. Only `t(key, { count })` lets `Intl.PluralRules` decide.

**Complex — right**
<code>
// ui/src/shared/i18n/locales/en-US/team.json:60
//   "delta": {
//     "added_one": "{{count}} added",
//     "removed_one": "{{count}} removed"
//   }
// ui/src/shared/i18n/locales/pt-BR/team.json:74-75
//   "added_one": "{{count}} adicionado",
//   "removed_one": "{{count}} removido"
import { useTranslation } from "react-i18next";

export function TeamAuditDelta({ added, removed }: { added: number; removed: number }) {
  const { t } = useTranslation();
  return (
    <span className="text-xs text-muted-foreground">
      {t("team:members.delta.added", { count: added })}
      {" · "}
      {t("team:members.delta.removed", { count: removed })}
    </span>
  );
}
</code>

**Complex — wrong**
<code>
import { useTranslation } from "react-i18next";

export function TeamAuditDelta({ added, removed }: { added: number; removed: number }) {
  const { t } = useTranslation();
  const addedWord = added === 1 ? "membro adicionado" : "membros adicionados";
  const removedWord = removed === 1 ? "membro removido" : "membros removidos";
  return (
    <span className="text-xs text-muted-foreground">
      {added} {addedWord} · {removed} {removedWord}
    </span>
  );
}
</code>
Why it fails: the Portuguese phrasing is hand-branched on the value and hardcoded in the component, duplicating the translator's job and guessing the category. Worse, it only models `singular`/`plural` — it cannot express languages with three, five, or six plural categories and cannot select a correct form for `count === 0`. The real `pt-BR/team.json` uses `{{count}} adicionado` / `{{count}} removido` via `_one`, leaving categorization to `Intl.PluralRules`.

### §3 — Translate each plural form in every locale's own plural order — a locale with `_few`/`_many` categories must declare them; do not assume "singular then plural" is universal.

**Simple — right**
<code>
{
  "items_zero": "no items",
  "items_one": "{{count}} item",
  "items_two": "{{count}} items",
  "items_few": "{{count}} items",
  "items_many": "{{count}} items",
  "items_other": "{{count}} items"
}
</code>

**Simple — wrong** — violates: "a locale with `_few`/`_many` categories must declare them; do not assume 'singular then plural' is universal"
<code>
{
  "items_one": "{{count}} item",
  "items_other": "{{count}} items"
}
// used as the ONLY locale resource for an Arabic (ar) audience
</code>
Why it fails: Arabic `Intl.PluralRules` selects between up to six categories (`_zero`/`_one`/`_two`/`_few`/`_many`/`_other`), but only `_one` and `_other` are declared. For a `count` of 2 the runtime looks for `_two`; for many counts it looks for `_few`/`_many`. With the key absent, i18next falls back to the base/default — the wrong word form ships silently.

**Complex — right**
<code>
// A locales set that declares every category the locale uses, in its own order.
// en-US/common.json
{
  "cart.items_zero": "no items",
  "cart.items_one": "{{count}} item",
  "cart.items_other": "{{count}} items"
}
// ar/common.json — must declare more than one/other for the same logical key
{
  "cart.items_zero": "لا عناصر",
  "cart.items_one": "عنصر واحد",
  "cart.items_two": "عنصران",
  "cart.items_few": "{{count}} عناصر",
  "cart.items_many": "{{count}} عنصرًا",
  "cart.items_other": "{{count}} عناصر"
}
</code>

**Complex — wrong**
<code>
// ar/common.json — mirrors the English two-form shape 1:1
{
  "cart.items_one": "عنصر واحد",
  "cart.items_other": "{{count}} عناصر"
}
</code>
Why it fails: the Arabic file copied the English `_one`/`_other` pair instead of declaring the forms Arabic actually uses. The category for `count === 2` (`_two`), for small groups (`_few`), and for large/many values (`_many`) have no key, so those counts render the fallback or a wrong form. Each locale must enumerate the categories its own plural rules select.

### §4 — Use the `count` variable inside each plural form's text (`You have {{count}} items`) so the visible number agrees with the selected form; never hardcode a visible count outside the message.

**Simple — right**
<code>
t("alerts.count", { count: 5 })
// alerts.count_one   = "{{count}} alert"
// alerts.count_other = "{{count}} alerts"   → "5 alerts"
</code>

**Simple — wrong** — violates: "never hardcode a visible count outside the message"
<code>
{5} {t("alerts.count", { count: 5 })}
// alerts.count_other = "alerts"   → renders "5 alerts" only by luck of an en-only literal
</code>
Why it fails: the numeral `5` is a sibling literal while the translation string owns no number, so they agree only because the hand-branch predicted English. If the resolved form were `_one` the phrase reads "1 alerts" (or the visible 5 disagrees with an `_one` string), and any reordering of numerals relative to the noun is impossible across locales. The number belongs inside the message via `{{count}}`.

**Complex — right**
<code>
// ui/src/shared/i18n/locales/en-US/delivery.json:121-123
//   "itemsCount": "{{count}} items",
//   "itemsCount_one": "{{count}} item",
//   "itemsCount_other": "{{count}} items"
import { useTranslation } from "react-i18next";

export function DraftCardContent({ draft }: { draft: DraftDelivery }) {
  const { t } = useTranslation();
  const itemCount = draft.items?.length ?? 0;
  return (
    <span className="text-sm text-muted-foreground">
      {t("delivery:multiDraft.itemsCount", { count: itemCount })}
    </span>
  );
}
</code>

**Complex — wrong**
<code>
import { useTranslation } from "react-i18next";

export function DraftCardContent({ draft }: { draft: DraftDelivery }) {
  const { t } = useTranslation();
  const itemCount = draft.items?.length ?? 0;
  return (
    <span className="text-sm text-muted-foreground">
      {itemCount} {t("delivery:multiDraft.itemsWord")}
    </span>
  );
}
</code>
Why it fails: the visible `{itemCount}` number is emitted outside the `t()` message while `delivery:multiDraft.itemsWord` carries no `{{count}}`, so nothing binds the number to the agreed form. `t("delivery:multiDraft.itemsWord")` resolves the same base string for every count, so the singular/plural decision that the real `itemsCount_one`/`itemsCount_other` keys encode is lost and the two halves can disagree. The `{{count}}` must live inside the localized string.

### §5 — Leverage the `_zero` suffix when `count` can be 0 to let each language phrase "no items" naturally; rely on i18next choosing `_zero` before the regular plural when present.

**Simple — right**
<code>
t("inbox.messages", { count: 0 })
// inbox.messages_zero  = "No messages"
// inbox.messages_one   = "{{count}} message"
// inbox.messages_other = "{{count}} messages"
</code>

**Simple — wrong** — violates: "rely on i18next choosing `_zero` before the regular plural when present"
<code>
t("inbox.messages", { count: 0 })
// inbox.messages_one   = "{{count}} message"
// inbox.messages_other = "{{count}} messages"
// (no _zero key declared)
</code>
Why it fails: most locales' plural rules classify `0` as `_other` (English does), so the page renders "0 messages" instead of a tailored "No messages". Because `_zero` is not declared, i18next falls through to the ordinary plural — the `_zero` form exists precisely to intercept `count === 0` and is skipped here.

**Complex — right**
<code>
// ui/src/shared/i18n/locales/en-US/common.json (representative — project ships en-US/pt-BR/es-US/fr-FR)
//   "drafts.badge_zero":  "No drafts",
//   "drafts.badge_one":   "{{count}} draft",
//   "drafts.badge_other": "{{count}} drafts"
// ui/src/shared/i18n/locales/pt-BR/common.json
//   "drafts.badge_zero":  "Nenhum rascunho",
//   "drafts.badge_one":   "{{count}} rascunho",
//   "drafts.badge_other": "{{count}} rascunhos"
import { useTranslation } from "react-i18next";

export function DraftBadge({ drafts }: { drafts: unknown[] }) {
  const { t } = useTranslation();
  return (
    <span className="inline-flex items-center rounded-full bg-muted px-2 text-xs">
      {t("common:drafts.badge", { count: drafts.length })}
    </span>
  );
}
</code>

**Complex — wrong**
<code>
import { useTranslation } from "react-i18next";

export function DraftBadge({ drafts }: { drafts: unknown[] }) {
  const { t } = useTranslation();
  const label = drafts.length === 0
    ? "No drafts"
    : t("dash:drafts.badge", { count: drafts.length });
  return (
    <span className="inline-flex items-center rounded-full bg-muted px-2 text-xs">{label}</span>
  );
}
</code>
Why it fails: the `"No drafts"` phrase is a hardcoded English literal, so a pt-BR user sees the untranslated text even though a `_zero` key would have produced `"Nenhum rascunho"`. It also splits a single numeric message into two divergent code paths. Declaring `drafts.zero` and passing only `count` keeps the "no items" phrasing inside the translation where each locale authors it.

### §6 — Pass `{ count, ordinal: true }` for ordinal plurals (`_ordinal_one`, `_ordinal_two`, `_ordinal_other`) instead of computing "st"/"nd"/"rd" yourself, since ordinal suffix rules also vary by locale.

**Simple — right**
<code>
t("rank.ordinal", { count: 3, ordinal: true })
// rank.ordinal_one   = "{{count}}st place"
// rank.ordinal_two   = "{{count}}nd place"
// rank.ordinal_few   = "{{count}}rd place"   (category selected per locale)
// rank.ordinal_other = "{{count}}th place"
</code>

**Simple — wrong** — violates: "pass `{ count, ordinal: true }` for ordinal plurals ... instead of computing 'st'/'nd'/'rd' yourself"
<code>
const suffix = n % 10 === 1 ? "st" : n % 10 === 2 ? "nd" : n % 10 === 3 ? "rd" : "th";
const label = `${n}${suffix} place`;
</code>
Why it fails: the suffix logic is a hand-rolled English heuristic hardcoded in JS. Ordinal categories differ per locale — e.g. English uses the special `1`/`2`/`few` forms only up to certain numbers, while French collapses nearly everything into one form — so the same `%10` rule produces wrong suffixes for non-English locals. Passing `ordinal: true` routes the number through the locale's ordinal `PluralRules`.

**Complex — right**
<code>
// ui/src/shared/i18n/locales/en-US/common.json (representative)
//   "leaderboard.rank_ordinal_one":   "{{count}}st",
//   "leaderboard.rank_ordinal_two":   "{{count}}nd",
//   "leaderboard.rank_ordinal_few":   "{{count}}rd",
//   "leaderboard.rank_ordinal_other": "{{count}}th"
// ui/src/shared/i18n/locales/fr-FR/common.json
//   "leaderboard.rank_ordinal_one":   "{{count}}er",
//   "leaderboard.rank_ordinal_other": "{{count}}e"
import { useTranslation } from "react-i18next";

export function MemberRank({ rank }: { rank: number }) {
  const { t } = useTranslation();
  return (
    <span className="font-semibold tabular-nums">
      {t("team:leaderboard.rank", { count: rank, ordinal: true })}
    </span>
  );
}
</code>

**Complex — wrong**
<code>
import { useTranslation } from "react-i18next";

export function MemberRank({ rank }: { rank: number }) {
  const { t } = useTranslation();
  const suffix = rank === 1 ? "st" : rank === 2 ? "nd" : rank === 3 ? "rd" : "th";
  return (
    <span className="font-semibold tabular-nums">{t("team:leaderboard.rank")}{suffix}</span>
  );
}
</code>
Why it fails: `"st"`/`"nd"`/`"rd"` is English ordinal logic pasted into JS and concatenated outside the message, so a French member sees an untranslated and locally-wrong suffix (French uses "1er" / "1e", not "st"/"th"). The suffix cannot live outside the phrase because ordinal rules are locale data. `{ count: rank, ordinal: true }` against `_ordinal_*` keys keeps every language's ordinal form inside its own translation.

—

File: /Users/diogo/.claude/agents/jbe-30yr-kb/examples/i18n--plurals.md
Covers: §1, §2, §3, §4, §5, §6 — all 6 rules in the i18n.md "Plurals" section.
Complex examples grounded in real project code: `t("delivery:multiDraft.itemsCount", { count: itemCount })` at ui/src/features/warehouse/components/multi-draft-recovery-modal.tsx:198 backed by `itemsCount`/`itemsCount_one`/`itemsCount_other` at ui/src/shared/i18n/locales/en-US/delivery.json:121-123 and pt-BR/delivery.json:121-123; `team:members.delta.added`/`removed` from ui/src/shared/i18n/locales/en-US/team.json:60 and pt-BR/team.json:74-75.
