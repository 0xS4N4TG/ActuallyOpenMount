"use client";

import { useState } from "react";
import { Ico } from "../Icons";

export function CopyCommand({ command, term = false }: { command: string; term?: boolean }) {
  const [done, setDone] = useState(false);
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(command);
      setDone(true);
      setTimeout(() => setDone(false), 2000);
    } catch {
      /* no clipboard access: the command is selectable on the page */
    }
  };
  return (
    <div className={term ? "cmd term-cmd" : "cmd"}>
      <code>{term && <span className="pr">~ %</span>}{term && " "}{command}</code>
      <button type="button" className="mini" onClick={copy} aria-live="polite">
        {done && <Ico id="check" />}
        {done ? "Copied" : "Copy"}
      </button>
    </div>
  );
}
