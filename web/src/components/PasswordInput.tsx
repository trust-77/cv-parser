"use client"; // the show/hide toggle needs the browser; without JavaScript the field stays a normal password

import { useState } from "react";

export function PasswordInput({ id, className }: { id: string; className: string }) {
  const [visible, setVisible] = useState(false);
  return (
    <div className="relative">
      <input id={id} name="password" type={visible ? "text" : "password"} required autoComplete="current-password"
             className={`${className} pr-24`} />
      <button type="button" onClick={() => setVisible((v) => !v)} aria-pressed={visible} aria-controls={id}
              className="absolute inset-y-0 right-0 my-1 mr-1 rounded px-3 text-xs font-medium text-ink-2 hover:bg-black/5">
        {visible ? "Masquer" : "Afficher"}
      </button>
    </div>
  );
}
