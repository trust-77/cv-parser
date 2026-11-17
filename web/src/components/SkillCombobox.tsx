"use client";
// Skills as removable chips + autocomplete (WAI-ARIA combobox pattern): ↑ ↓ to move, Enter to add,
// Backspace on an empty field removes the last chip, Escape closes the list.
// The suggestions come from the server (props): the browser never calls the API.
import { useId, useState } from "react";

export type SkillOption = { name: string; category: string; count: number };

export function SkillCombobox({ options, selected, onChange }: {
  options: SkillOption[]; selected: string[]; onChange: (skills: string[]) => void;
}) {
  const id = useId();
  const [text, setText] = useState("");
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(0);

  const needle = text.trim().toLowerCase();
  const chosen = new Set(selected.map((s) => s.toLowerCase()));
  const suggestions = options
    .filter((o) => !chosen.has(o.name) && (!needle || o.name.includes(needle)))
    .sort((a, b) => Number(b.name.startsWith(needle)) - Number(a.name.startsWith(needle))) // prefix matches first
    .slice(0, 8);

  const add = (name: string) => {
    const value = name.trim();
    if (value && !chosen.has(value.toLowerCase()) && selected.length < 10) onChange([...selected, value]);
    setText("");
    setActive(0);
  };
  const remove = (name: string) => onChange(selected.filter((s) => s !== name));

  const onKeyDown = (e: React.KeyboardEvent<HTMLInputElement>) => {
    if (e.key === "ArrowDown") { e.preventDefault(); setOpen(true); setActive((a) => Math.min(a + 1, suggestions.length - 1)); }
    else if (e.key === "ArrowUp") { e.preventDefault(); setActive((a) => Math.max(a - 1, 0)); }
    else if (e.key === "Enter") {
      e.preventDefault(); // never submit the whole form from this field
      const pick = open ? suggestions[active]?.name : undefined;
      add(pick ?? text);    // a free text is accepted too: the API resolves aliases ("js" → javascript)
    } else if (e.key === "Escape") setOpen(false);
    else if (e.key === "Backspace" && !text && selected.length) remove(selected[selected.length - 1]!);
  };

  const listId = `${id}-list`;
  return (
    <div className="relative">
      <div className="flex min-h-10 flex-wrap items-center gap-1.5 rounded-lg border border-line bg-white px-2 py-1.5 focus-within:border-brand focus-within:ring-2 focus-within:ring-brand/20">
        {selected.map((s) => (
          <span key={s} className="inline-flex items-center gap-1 rounded-md bg-brand/10 py-0.5 pl-2 pr-1 text-sm text-brand-dark">
            {s}
            <button type="button" onClick={() => remove(s)} aria-label={`Retirer ${s}`}
                    className="rounded px-1 leading-none text-brand-dark/70 hover:bg-brand/15 hover:text-brand-dark">×</button>
          </span>
        ))}
        <input id={id} type="text" value={text} placeholder={selected.length ? "" : "python, docker…"}
               role="combobox" aria-expanded={open && suggestions.length > 0} aria-controls={listId} aria-autocomplete="list"
               aria-activedescendant={open && suggestions[active] ? `${listId}-${active}` : undefined}
               aria-label="Ajouter une compétence"
               onChange={(e) => { setText(e.target.value); setOpen(true); setActive(0); }}
               onFocus={() => setOpen(true)} onBlur={() => setTimeout(() => setOpen(false), 120)} onKeyDown={onKeyDown}
               className="min-w-24 flex-1 border-0 bg-transparent p-0.5 text-sm outline-none focus:outline-none" />
      </div>
      {open && suggestions.length > 0 && (
        <ul id={listId} role="listbox" className="absolute z-30 mt-1 max-h-64 w-full overflow-auto rounded-lg border border-line bg-white py-1 shadow-lg">
          {suggestions.map((o, i) => (
            <li key={o.name} id={`${listId}-${i}`} role="option" aria-selected={i === active}
                onMouseDown={(e) => { e.preventDefault(); add(o.name); }} onMouseEnter={() => setActive(i)}
                className={`flex cursor-pointer items-center justify-between px-3 py-1.5 text-sm ${i === active ? "bg-brand/10" : ""}`}>
              <span className="text-ink">{o.name}</span>
              <span className="text-xs tabular-nums text-muted">{o.count} candidat{o.count > 1 ? "s" : ""}</span>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
