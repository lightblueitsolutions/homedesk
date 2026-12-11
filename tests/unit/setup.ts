import { afterEach } from "vitest";
import { cleanup } from "@testing-library/react";

afterEach(() => cleanup());

// Screens render as a company whose word for a branch is "Branch" (the demo and test companies,
// DL-2761), so texts read as they did before the company's own word (standard 3.2).
import { setBrowserWords } from "@/core/i18n/words";
setBrowserWords({ branch: "Branch", branches: "Branches", head: "Branch head" });
