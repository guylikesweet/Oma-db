export function csvCell(value: unknown): string {
  let raw = value && typeof value === "object" ? JSON.stringify(value) : String(value ?? "");
  const leading = raw.trimStart();
  const formulaLike = /^[=+\-@]/.test(leading);
  const numericLiteral = /^[+-]?\d+(?:\.\d+)?$/.test(leading);
  if (formulaLike && !numericLiteral) raw = "'" + raw;
  return '"' + raw.replace(/"/g, '""') + '"';
}
