/* @ds-bundle: {"format":4,"namespace":"HomeDesk","components":[{"name":"Sidebar"},{"name":"PageHeader"},{"name":"Button"},{"name":"Badge"},{"name":"Field"},{"name":"Card"},{"name":"StatTile"},{"name":"DataTable"},{"name":"Tabs"},{"name":"StageTrack"},{"name":"Dialog"},{"name":"Icon"}] */
(function (global) {
  "use strict";
  var React = global.React;
  var h = React.createElement;

  function cx() {
    var out = [];
    for (var i = 0; i < arguments.length; i++) {
      var a = arguments[i];
      if (!a) continue;
      if (typeof a === "string") out.push(a);
      else if (typeof a === "object") {
        for (var k in a) if (a[k]) out.push(k);
      }
    }
    return out.join(" ");
  }

  /* ---------------- Icon ----------------
     A small set drawn in the Lucide idiom (24x24 box, 2px round strokes) so
     previews and components never depend on a CDN. Product code installs
     lucide-react and passes those nodes in; the API is the same.          */
  var P = {
    grid: [["rect", { x: 3, y: 3, width: 7.5, height: 7.5, rx: 2 }], ["rect", { x: 13.5, y: 3, width: 7.5, height: 7.5, rx: 2 }], ["rect", { x: 3, y: 13.5, width: 7.5, height: 7.5, rx: 2 }], ["rect", { x: 13.5, y: 13.5, width: 7.5, height: 7.5, rx: 2 }]],
    orders: [["rect", { x: 5, y: 4, width: 14, height: 17, rx: 2.5 }], ["path", { d: "M9 4V3h6v1" }], ["path", { d: "M9 10h6M9 14h6M9 18h3" }]],
    truck: [["rect", { x: 2, y: 7, width: 12, height: 9, rx: 1.5 }], ["path", { d: "M14 10h4l3 3v3h-7z" }], ["circle", { cx: 7, cy: 18, r: 2 }], ["circle", { cx: 17.5, cy: 18, r: 2 }]],
    flask: [["path", { d: "M9 3h6v5l4.2 9A2 2 0 0 1 17.4 20H6.6a2 2 0 0 1-1.8-3L9 8z" }], ["path", { d: "M7.2 14h9.6" }]],
    pill: [["rect", { x: 2.5, y: 8, width: 19, height: 8, rx: 4, transform: "rotate(-40 12 12)" }], ["path", { d: "M9 9l6 6", transform: "rotate(-40 12 12)" }]],
    bed: [["path", { d: "M3 18V8" }], ["path", { d: "M3 12h14a4 4 0 0 1 4 4v2" }], ["path", { d: "M3 18h18" }], ["circle", { cx: 8, cy: 9, r: 2 }]],
    users: [["circle", { cx: 9, cy: 8, r: 3.2 }], ["path", { d: "M3 19a6 6 0 0 1 12 0" }], ["path", { d: "M16 5.5a3 3 0 0 1 0 5" }], ["path", { d: "M17.5 14.5A5 5 0 0 1 21 19" }]],
    wallet: [["rect", { x: 3, y: 6, width: 18, height: 13, rx: 2.5 }], ["path", { d: "M3 10h18" }], ["circle", { cx: 16.5, cy: 14.5, r: 1.2, fill: "currentColor", stroke: "none" }]],
    chart: [["path", { d: "M4 20V11M10 20V5M16 20v-6M22 20H2" }]],
    settings: [["circle", { cx: 12, cy: 12, r: 3.2 }], ["path", { d: "M12 2v3M12 19v3M4.2 6.2l2.1 2.1M17.7 15.7l2.1 2.1M2 12h3M19 12h3M4.2 17.8l2.1-2.1M17.7 8.3l2.1-2.1" }]],
    search: [["circle", { cx: 11, cy: 11, r: 6.5 }], ["path", { d: "M16 16l4.5 4.5" }]],
    chevronDown: [["path", { d: "M6 9.5l6 6 6-6" }]],
    chevronRight: [["path", { d: "M9.5 6l6 6-6 6" }]],
    check: [["path", { d: "M5 12.5l4.5 4.5L19 7" }]],
    alert: [["circle", { cx: 12, cy: 12, r: 9 }], ["path", { d: "M12 7.5v6" }], ["circle", { cx: 12, cy: 16.8, r: 1.1, fill: "currentColor", stroke: "none" }]],
    clock: [["circle", { cx: 12, cy: 12, r: 9 }], ["path", { d: "M12 7v5.2l3.4 2" }]],
    plus: [["path", { d: "M12 5v14M5 12h14" }]],
    filter: [["path", { d: "M3 5h18l-7 8v6l-4-2v-4z" }]],
    panelLeft: [["rect", { x: 3, y: 4, width: 18, height: 16, rx: 2.5 }], ["path", { d: "M9.5 4v16" }]],
    bell: [["path", { d: "M6.5 9.5a5.5 5.5 0 0 1 11 0c0 4 1.5 5.5 1.5 5.5H5s1.5-1.5 1.5-5.5z" }], ["path", { d: "M10 18.5a2 2 0 0 0 4 0" }]],
    x: [["path", { d: "M6 6l12 12M18 6L6 18" }]],
    arrowUp: [["path", { d: "M12 19V5M6 11l6-6 6 6" }]],
    arrowDown: [["path", { d: "M12 5v14M6 13l6 6 6-6" }]],
    more: [["circle", { cx: 5.5, cy: 12, r: 1.4, fill: "currentColor", stroke: "none" }], ["circle", { cx: 12, cy: 12, r: 1.4, fill: "currentColor", stroke: "none" }], ["circle", { cx: 18.5, cy: 12, r: 1.4, fill: "currentColor", stroke: "none" }]],
    pin: [["path", { d: "M12 21s6.5-6 6.5-11a6.5 6.5 0 0 0-13 0C5.5 15 12 21 12 21z" }], ["circle", { cx: 12, cy: 10, r: 2.4 }]],
    receipt: [["path", { d: "M5 21V4.5A1.5 1.5 0 0 1 6.5 3h11A1.5 1.5 0 0 1 19 4.5V21l-3.5-2-3.5 2-3.5-2z" }], ["path", { d: "M9 8h6M9 12h6" }]],
    spark: [["path", { d: "M12 3l1.9 5.6L19.5 10l-5.6 1.9L12 17.5l-1.9-5.6L4.5 10l5.6-1.4z" }]],
    wrench: [["path", { d: "M15.5 3a5.5 5.5 0 0 0-5 7.7L3.6 17.6a2 2 0 0 0 2.8 2.8l6.9-6.9A5.5 5.5 0 1 0 15.5 3z" }], ["circle", { cx: 16.6, cy: 7.4, r: 1.3, fill: "currentColor", stroke: "none" }]],
    bolt: [["path", { d: "M13.5 2.5L5 13.5h5.5L10 21.5 19 10.5h-5.5z" }]],
    package: [["path", { d: "M12 3l8 4.3v9.4L12 21l-8-4.3V7.3z" }], ["path", { d: "M4 7.3l8 4.3 8-4.3M12 11.6V21" }]],
    cart: [["circle", { cx: 9.5, cy: 19, r: 1.6 }], ["circle", { cx: 17.5, cy: 19, r: 1.6 }], ["path", { d: "M2.5 3.5h2.4l2.3 11h11.1l1.9-7.6H6.3" }]],
    utensils: [["path", { d: "M6 3v7a2.5 2.5 0 0 0 5 0V3" }], ["path", { d: "M8.5 10.5V21" }], ["path", { d: "M17.5 3c-1.7 1-2.5 2.8-2.5 5.2V13h3V3z" }], ["path", { d: "M18 13v8" }]],
    shirt: [["path", { d: "M9 3l3 2.2L15 3l5 3-2.2 3.6L16 8.6V21H8V8.6L6.2 9.6 4 6z" }]],
    broom: [["path", { d: "M15.5 3.5l5 5" }], ["path", { d: "M13 6l5 5-6.2 2.1L9 10.3z" }], ["path", { d: "M9 10.3L3.5 18.5 5 20l8.2-5.5" }]]
  };

  function Icon(props) {
    var name = props.name;
    var size = props.size || 20;
    var def = P[name] || P.grid;
    var kids = def.map(function (node, i) {
      return h(node[0], Object.assign({ key: i }, node[1]));
    });
    return h(
      "svg",
      {
        viewBox: "0 0 24 24",
        width: size,
        height: size,
        fill: "none",
        stroke: "currentColor",
        strokeWidth: props.strokeWidth || 1.9,
        strokeLinecap: "round",
        strokeLinejoin: "round",
        "aria-hidden": "true",
        focusable: "false"
      },
      kids
    );
  }
  Icon.names = Object.keys(P);

  /* ---------------- Button ---------------- */
  function Button(props) {
    var variant = props.variant || "secondary";
    var size = props.size || "md";
    var iconOnly = !props.children && (props.icon || props.iconRight);
    return h(
      "button",
      {
        type: props.type || "button",
        className: cx(
          "hd-btn hd-focusable",
          "hd-btn--" + variant,
          size !== "md" && "hd-btn--" + size,
          props.fullWidth && "hd-btn--full",
          iconOnly && "hd-btn--icon-only",
          props.className
        ),
        disabled: props.disabled,
        onClick: props.onClick,
        title: props.title,
        "aria-label": props["aria-label"] || (iconOnly ? props.title : undefined),
        "data-acts-at-once": props.actsAtOnce ? "" : undefined
      },
      props.icon ? h("span", { className: "hd-btn__icon" }, props.icon) : null,
      props.children ? h("span", null, props.children) : null,
      props.iconRight ? h("span", { className: "hd-btn__icon" }, props.iconRight) : null
    );
  }

  /* ---------------- Badge ---------------- */
  function Badge(props) {
    var tone = props.tone || "neutral";
    var marker = props.glyph
      ? h("span", { className: "hd-badge__glyph" }, props.glyph)
      : props.dot === false
        ? null
        : h("span", { className: "hd-badge__dot" });
    return h(
      "span",
      { className: cx("hd-badge", "hd-badge--" + tone, props.className) },
      marker,
      h("span", null, props.children)
    );
  }

  function Count(props) {
    return h("span", { className: cx("hd-badge hd-badge--count", props.className) }, props.children);
  }

  /* ---------------- Field ---------------- */
  function Field(props) {
    var id = props.id || props.name;
    return h(
      "div",
      { className: cx("hd-field", props.className) },
      props.label
        ? h(
            "label",
            { className: "hd-field__label", htmlFor: id },
            props.label,
            props.required ? h("span", { className: "hd-field__req", "aria-hidden": "true" }, "*") : null
          )
        : null,
      props.children,
      props.error
        ? h("span", { className: "hd-field__error" }, h("span", { className: "hd-badge__glyph" }, h(Icon, { name: "alert", size: 12 })), props.error)
        : props.hint
          ? h("span", { className: "hd-field__hint" }, props.hint)
          : null
    );
  }

  function Input(props) {
    var rest = Object.assign({}, props);
    delete rest.invalid;
    delete rest.mono;
    return h(
      "input",
      Object.assign(rest, {
        className: cx("hd-input hd-focusable", props.invalid && "hd-input--invalid", props.mono && "hd-input--mono", props.className)
      })
    );
  }

  function Select(props) {
    var rest = Object.assign({}, props);
    delete rest.options;
    return h(
      "span",
      { className: "hd-select-wrap" },
      h(
        "select",
        Object.assign(rest, { className: cx("hd-select hd-focusable", props.className) }),
        (props.options || []).map(function (o) {
          return h("option", { key: o.value, value: o.value }, o.label);
        })
      ),
      h("span", { className: "hd-select-wrap__caret" }, h(Icon, { name: "chevronDown", size: 16 }))
    );
  }

  /* ---------------- Card ---------------- */
  function Card(props) {
    return h(
      "section",
      { className: cx("hd-card", props.className) },
      props.title || props.actions
        ? h(
            "header",
            { className: "hd-card__head" },
            h(
              "div",
              null,
              h("h3", { className: "hd-card__title" }, props.title),
              props.subtitle ? h("p", { className: "hd-card__sub" }, props.subtitle) : null
            ),
            props.actions ? h("div", { className: "hd-page-head__actions" }, props.actions) : null
          )
        : null,
      h("div", { className: cx("hd-card__body", props.flush && "hd-card__body--flush") }, props.children),
      props.footer ? h("footer", { className: "hd-card__foot" }, props.footer) : null
    );
  }

  /* ---------------- StatTile ---------------- */
  function StatTile(props) {
    var d = props.delta;
    var dir = d ? d.direction || "flat" : null;
    return h(
      "div",
      { className: cx("hd-stat", props.className) },
      h(
        "span",
        { className: "hd-stat__label" },
        props.icon ? h("span", { className: "hd-btn__icon" }, props.icon) : null,
        props.label
      ),
      h(
        "div",
        { className: "hd-stat__row" },
        h("span", { className: "hd-stat__value" }, props.value),
        props.unit ? h("span", { className: "hd-stat__unit" }, props.unit) : null,
        d
          ? h(
              "span",
              { className: "hd-stat__delta hd-stat__delta--" + dir },
              h("span", { className: "hd-badge__glyph" }, h(Icon, { name: dir === "down" ? "arrowDown" : "arrowUp", size: 12 })),
              d.value
            )
          : null
      ),
      props.caption ? h("span", { className: "hd-stat__caption" }, props.caption) : null
    );
  }

  /* ---------------- Tabs ---------------- */
  function Tabs(props) {
    var items = props.items || [];
    return h(
      "div",
      { className: cx("hd-tabs", props.className), role: "tablist" },
      items.map(function (it) {
        var active = it.id === props.value;
        return h(
          "button",
          {
            key: it.id,
            type: "button",
            role: "tab",
            "aria-selected": active ? "true" : "false",
            className: cx("hd-tab hd-focusable", active && "hd-tab--active"),
            onClick: function () {
              props.onChange && props.onChange(it.id);
            }
          },
          it.label,
          it.count != null ? h(Count, null, it.count) : null
        );
      })
    );
  }

  /* ---------------- DataTable ---------------- */
  function DataTable(props) {
    var cols = props.columns || [];
    var rows = props.rows || [];
    return h(
      "div",
      { className: cx("hd-table-wrap", props.className) },
      h(
        "table",
        { className: cx("hd-table", props.dense && "hd-table--dense") },
        h(
          "thead",
          null,
          h(
            "tr",
            null,
            cols.map(function (c) {
              return h(
                "th",
                { key: c.key, style: { width: c.width, textAlign: c.align || (c.numeric ? "right" : "left") } },
                c.header
              );
            })
          )
        ),
        h(
          "tbody",
          null,
          rows.length
            ? rows.map(function (r, i) {
                return h(
                  "tr",
                  {
                    key: r.id || i,
                    "data-selected": r.selected ? "true" : undefined,
                    className: cx(props.onRowClick && "hd-table__row--click"),
                    onClick: props.onRowClick ? function () { props.onRowClick(r); } : undefined
                  },
                  cols.map(function (c, ci) {
                    return h(
                      "td",
                      {
                        key: c.key,
                        className: cx(c.numeric && "hd-table__num", c.code && "hd-table__code", ci === 0 && !c.numeric && "hd-table__primary"),
                        // HomeDesk: the column name, so a phone can show each row as a stacked card.
                        "data-label": typeof c.header === "string" ? c.header : undefined,
                        style: { textAlign: c.align }
                      },
                      typeof c.render === "function" ? c.render(r) : r[c.key]
                    );
                  })
                );
              })
            : h("tr", null, h("td", { colSpan: cols.length, className: "hd-table__empty" }, props.empty || "Nothing here yet."))
        )
      )
    );
  }

  /* ---------------- StageTrack ---------------- */
  function StageTrack(props) {
    var stages = props.stages || [];
    var vertical = props.orientation === "vertical";
    return h(
      "div",
      { className: cx("hd-stages", vertical && "hd-stages--vertical", props.className) },
      stages.map(function (s, i) {
        var state = s.state || "todo";
        return h(
          "div",
          { key: s.id || i, className: cx("hd-stage", "hd-stage--" + state) },
          h(
            "div",
            { className: "hd-stage__body" },
            h(
              "span",
              { className: "hd-stage__mark" },
              state === "done" ? h(Icon, { name: "check", size: 12, strokeWidth: 2.6 }) : i + 1
            ),
            h(
              "div",
              { className: "hd-stage__text" },
              h("span", { className: "hd-stage__label" }, s.label),
              s.meta ? h("span", { className: "hd-stage__meta" }, s.meta) : null
            )
          ),
          !vertical && i < stages.length - 1
            ? h("span", { className: cx("hd-stage__bar", state === "done" && "hd-stage__bar--done") })
            : null
        );
      })
    );
  }

  /* ---------------- PageHeader ---------------- */
  function PageHeader(props) {
    var crumbs = props.breadcrumbs || [];
    return h(
      "header",
      { className: cx("hd-page-head", props.className) },
      crumbs.length
        ? h(
            "nav",
            { className: "hd-page-head__crumbs", "aria-label": "Breadcrumb" },
            crumbs.map(function (c, i) {
              return h(
                React.Fragment,
                { key: i },
                i ? h("span", { className: "hd-nav__chev", "aria-hidden": "true" }, h(Icon, { name: "chevronRight", size: 12 })) : null,
                i === crumbs.length - 1 ? h("b", null, c) : h("span", null, c)
              );
            })
          )
        : null,
      h(
        "div",
        { className: "hd-page-head__row" },
        h(
          "div",
          null,
          h("h1", { className: "hd-page-head__title" }, props.title),
          props.meta ? h("div", { className: "hd-page-head__meta" }, props.meta) : null
        ),
        props.actions ? h("div", { className: "hd-page-head__actions" }, props.actions) : null
      ),
      props.tabs || null
    );
  }

  /* ---------------- Dialog ---------------- */
  function Dialog(props) {
    if (props.open === false) return null;
    return h(
      "div",
      { className: "hd-dialog-scrim", onClick: props.onClose },
      h(
        "div",
        {
          className: cx("hd-dialog", props.size === "wide" && "hd-dialog--wide", props.className),
          role: "dialog",
          "aria-modal": "true",
          onClick: function (e) { e.stopPropagation(); }
        },
        h(
          "header",
          { className: "hd-dialog__head" },
          h(
            "div",
            null,
            h("h2", { className: "hd-dialog__title" }, props.title),
            props.description ? h("p", { className: "hd-dialog__desc" }, props.description) : null
          ),
          props.onClose
            ? h(Button, { variant: "ghost", size: "sm", icon: h(Icon, { name: "x", size: 16 }), title: "Close", onClick: props.onClose })
            : null
        ),
        props.children ? h("div", { className: "hd-dialog__body" }, props.children) : null,
        props.footer ? h("footer", { className: "hd-dialog__foot" }, props.footer) : null
      )
    );
  }

  /* ---------------- Sidebar ---------------- */
  function matches(item, q) {
    return item.label.toLowerCase().indexOf(q) > -1;
  }

  function NavItem(props) {
    var it = props.item;
    var active = props.activeId === it.id;
    var hasKids = !!(it.items && it.items.length);
    var open = props.openItems.indexOf(it.id) > -1;
    return h(
      React.Fragment,
      null,
      h(
        "button",
        {
          type: "button",
          className: cx("hd-nav hd-focusable", active && "hd-nav--active", hasKids && open && "hd-nav--open", props.sub && "hd-nav--sub"),
          title: props.collapsed ? it.label : undefined,
          "aria-current": active ? "page" : undefined,
          "aria-expanded": hasKids ? (open ? "true" : "false") : undefined,
          onClick: function () {
            if (hasKids) props.onToggleItem(it.id);
            props.onNavigate && props.onNavigate(it.id, it);
          }
        },
        it.icon ? h("span", { className: "hd-nav__icon" }, it.icon) : null,
        h("span", { className: "hd-nav__label" }, it.label),
        it.count != null ? h("span", { className: cx("hd-nav__count", it.alert && "hd-nav__count--alert") }, it.count) : null,
        hasKids ? h("span", { className: "hd-nav__chev" }, h(Icon, { name: "chevronRight", size: 12 })) : null
      ),
      hasKids && open && !props.collapsed
        ? h(
            "div",
            { className: "hd-rail__sub" },
            it.items.map(function (k) {
              return h(NavItem, Object.assign({}, props, { key: k.id, item: k, sub: true }));
            })
          )
        : null
    );
  }

  function Sidebar(props) {
    var controlled = props.collapsed != null;
    var state = React.useState(false);
    var collapsed = controlled ? props.collapsed : state[0];
    var setCollapsed = function (v) {
      if (!controlled) state[1](v);
      props.onCollapsedChange && props.onCollapsedChange(v);
    };
    var groups = props.groups || [];
    var closed = React.useState(
      groups.filter(function (g) { return g.defaultOpen === false; }).map(function (g) { return g.id; })
    );
    var openItems = React.useState(props.defaultOpenItems || []);
    var query = React.useState("");
    var q = query[0].trim().toLowerCase();

    function toggleGroup(id) {
      var list = closed[0];
      closed[1](list.indexOf(id) > -1 ? list.filter(function (x) { return x !== id; }) : list.concat([id]));
    }
    function toggleItem(id) {
      var list = openItems[0];
      openItems[1](list.indexOf(id) > -1 ? list.filter(function (x) { return x !== id; }) : list.concat([id]));
    }

    var navProps = {
      activeId: props.activeId,
      collapsed: collapsed,
      openItems: q ? [] : openItems[0],
      onToggleItem: toggleItem,
      onNavigate: props.onNavigate
    };

    var body;
    if (q) {
      var hits = [];
      groups.forEach(function (g) {
        (g.items || []).forEach(function (it) {
          if (matches(it, q)) hits.push(it);
          (it.items || []).forEach(function (k) {
            if (matches(k, q)) hits.push(k);
          });
        });
      });
      body = h(
        "div",
        { className: "hd-rail__group" },
        h("div", { className: "hd-rail__group-head", style: { cursor: "default" } }, hits.length + (hits.length === 1 ? " match" : " matches")),
        h(
          "div",
          { className: "hd-rail__items" },
          hits.map(function (it) {
            return h(NavItem, Object.assign({}, navProps, { key: it.id, item: { id: it.id, label: it.label, icon: it.icon, count: it.count, alert: it.alert } }));
          })
        )
      );
    } else {
      body = groups.map(function (g) {
        var isClosed = closed[0].indexOf(g.id) > -1;
        return h(
          "div",
          { key: g.id, className: cx("hd-rail__group", isClosed && "hd-rail__group--closed") },
          g.label
            ? h(
                "button",
                {
                  type: "button",
                  className: "hd-rail__group-head hd-focusable",
                  "aria-expanded": isClosed ? "false" : "true",
                  onClick: function () { toggleGroup(g.id); }
                },
                h("span", null, g.label),
                h("span", { className: "hd-rail__group-chev" }, h(Icon, { name: "chevronDown", size: 12 }))
              )
            : null,
          h(
            "div",
            { className: "hd-rail__items" },
            (g.items || []).map(function (it) {
              return h(NavItem, Object.assign({}, navProps, { key: it.id, item: it }));
            })
          )
        );
      });
    }

    var product = props.product || {};
    var branch = props.branch;
    var user = props.user;

    return h(
      "nav",
      { className: cx("hd-rail", collapsed && "hd-rail--collapsed", props.className), "aria-label": "Main" },
      h(
        "div",
        { className: "hd-rail__brand" },
        product.mark ? h("span", { className: "hd-rail__mark" }, product.mark) : null,
        h("span", { className: "hd-rail__wordmark" }, product.wordmark || product.name || "HomeDesk"),
        h("span", { style: { flex: "1 1 auto" } }),
        h(Button, {
          variant: "ghost",
          size: "sm",
          className: "hd-rail__collapse",
          icon: h(Icon, { name: "panelLeft", size: 16 }),
          title: collapsed ? "Expand navigation" : "Collapse navigation",
          onClick: function () { setCollapsed(!collapsed); }
        })
      ),
      branch
        ? h(
            "button",
            { type: "button", className: "hd-rail__switch hd-focusable", onClick: props.onBranchChange, title: collapsed ? branch.name : undefined },
            h("span", { className: "hd-nav__icon" }, h(Icon, { name: "pin", size: 18 })),
            h(
              "span",
              { className: "hd-rail__switch-text" },
              h("span", { className: "hd-rail__switch-kicker" }, branch.label || "Branch"),
              h("span", { className: "hd-rail__switch-name" }, branch.name)
            ),
            h("span", { className: "hd-rail__switch-caret" }, h(Icon, { name: "chevronDown", size: 16 }))
          )
        : null,
      props.searchable === false
        ? null
        : h(
            "div",
            { className: "hd-rail__search" },
            h("span", { className: "hd-rail__search-icon" }, h(Icon, { name: "search", size: 16 })),
            h("input", {
              className: "hd-focusable",
              type: "search",
              value: query[0],
              placeholder: "Jump to…",
              "aria-label": "Filter navigation",
              onChange: function (e) { query[1](e.target.value); }
            })
          ),
      h("div", { className: "hd-rail__scroll" }, body),
      props.footerItems || user
        ? h(
            "div",
            { className: "hd-rail__foot" },
            (props.footerItems || []).map(function (it) {
              return h(NavItem, Object.assign({}, navProps, { key: it.id, item: it }));
            }),
            user
              ? h(
                  "button",
                  { type: "button", className: "hd-rail__user hd-focusable", onClick: props.onUserClick, title: collapsed ? user.name : undefined },
                  h("span", { className: "hd-rail__avatar" }, user.initials),
                  h(
                    "span",
                    { className: "hd-rail__user-text" },
                    h("span", { className: "hd-rail__user-name" }, user.name),
                    h("span", { className: "hd-rail__user-role" }, user.role)
                  )
                )
              : null
          )
        : null
    );
  }

  global.HomeDesk = {
    Sidebar: Sidebar,
    PageHeader: PageHeader,
    Button: Button,
    Badge: Badge,
    Count: Count,
    Field: Field,
    Input: Input,
    Select: Select,
    Card: Card,
    StatTile: StatTile,
    DataTable: DataTable,
    Tabs: Tabs,
    StageTrack: StageTrack,
    Dialog: Dialog,
    Icon: Icon,
    cx: cx
  };
})(globalThis);
