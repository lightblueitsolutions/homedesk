import * as React from "react";

// The design system bundle is a classic script that reads React from the global scope.
(globalThis as unknown as { React: typeof React }).React = React;
