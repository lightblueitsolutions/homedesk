/**
 * The product's name (standard 6.1 §16, DL-3661). Shared code, language texts, email subjects and
 * the AI connector read it from here and never write it literally. Language texts use {Product},
 * which t() fills by itself.
 *
 * One value for every company: HomeDesk is not white-labelled (project rule 8.5), so this is not a
 * company setting.
 */
export const PRODUCT_NAME = "HomeDesk";
