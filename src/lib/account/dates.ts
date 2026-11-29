// Moved to src/lib/format/date.ts (task F1). Kept as a re-export so existing
// call sites keep working until F2/F3 switch them to "@/lib/format".
export { formatDay, formatDayTime } from "@/lib/format/date";
export type { DateLang } from "@/lib/format/date";
