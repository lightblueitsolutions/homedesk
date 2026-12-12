# Tier C card: product name in the retention texts (standard 6.1 §16)

## TC-P10M16-01 · One retention screen text uses {Product}

**What changes:** one sentence in the retention (clean-up) language file now writes `{Product}` instead of the product name. The screen shows exactly the same words, because `{Product}` is filled with "HomeDesk".

**Why it is Tier C:** the retention file belongs to a compliance area, so the Tier C check flags any change to it.

**What could go wrong:** nothing a person can see; a unit test checks that `{Product}` is filled.

**Recommendation:** Approve.
