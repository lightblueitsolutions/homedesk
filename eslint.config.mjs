import nextVitals from "eslint-config-next/core-web-vitals";
import nextTs from "eslint-config-next/typescript";

const config = [
  ...nextVitals,
  ...nextTs,
  {
    ignores: [
      ".next/**",
      "docs/**",
      "src/core/ui/ds/**",
      "node_modules/**",
      "**/*.generated.ts",
      "public/bill-reader/**",
    ],
  },
  {
    // G14: no hard-coded user-facing text in components. Text comes from src/locales.
    files: ["src/**/*.tsx"],
    rules: {
      "react/jsx-no-literals": ["error", { noStrings: false, allowedStrings: ["·", "/", "—"] }],
    },
  },
  { files: ["tests/**", "scripts/**"], rules: { "react/jsx-no-literals": "off" } },
];

export default config;
