## Put the review first
Use Linear's compact navigation and Polaris's clear actions. When they pull in different directions, keep the chrome compact and give the content room. These are Diffdesk rules, not measurements copied from either system.

- **Keep context.** Opening a ticket, file, or definition should preserve the review tab, scroll position, selection, and draft. Provide a visible way back.
- **Keep controls predictable.** Put navigation on the left, actions on the right, and secondary commands in the overflow menu or command palette. Don't repeat the same title in the tab, toolbar, and page.
- **Use the lightest container that works.** Group related rows with spacing first, then a divider. Reserve raised surfaces for distinct content, such as a discussion over a diff. Don't put a card around every row.

## Space by task
- **Start on a 4 pt grid.** Use 4 pt between closely related items, 8 pt between an icon and label, 12–16 pt inside panels, and 20–24 pt between reading sections. Keep existing optical adjustments where they improve alignment.
- **Scanning:** align IDs, titles, status markers, and counts across rows. Show a shared status once in the group header. Keep the title readable before showing optional metadata.
- **Reading:** center descriptions and discussions in a column around 600–680 pt wide. Move a date column below the metadata before it crowds the title.
- **Code:** let the diff use the available width. Keep gutters aligned across changed, selected, and wrapped lines. Don't apply the prose width limit to code.

## Make hierarchy visible
- **Type:** use Inter for the interface. Start with 10–11 pt for chrome, 12–14 pt for reading, and 18–23 pt for page titles. Use Devin Mono for code and numeric diffs.
- **Icons:** use the shared `Icon` component, which sizes a symbol just under the size of the text beside it. An icon is never bigger than its label, and icons beside the same text match.
- **Emphasis:** use weight and spacing before color. Keep supporting text secondary, not illegible. Give the active item a persistent marker distinct from hover and keyboard focus.
- **Meaning:** in diffs, use red and green for deletions and additions, with minus and plus signs. Use blue for navigation and selection. Never rely on color alone for status or errors.
- **Appearance:** use semantic foreground and surface colors. Check light and dark modes separately. Target at least 4.5:1 contrast for normal text and 3:1 for large text and essential control boundaries.

## Make actions clear
- **One primary action per task.** Use a verb that names the outcome, such as “Approve PR.” Confirm publishing and merging with the target and consequences visible. Don't show a working-looking control for an unavailable action.
- **Keyboard and pointer:** keep focus visible, give icon buttons an accessible name and help text, and provide keyboard access to hover actions. Aim for at least a 24 × 24 pt hit area even when the icon is smaller.
- **Feedback:** keep cached results visible during refresh. Distinguish first load, no matches, no content, and failed requests. Explain how to recover without discarding the user's work.

## Audit before shipping
- [ ] Preview the shared production component, not a catalog-only copy. Use local fixtures for every action.
- [ ] Check 256 pt for sidebar components, 420 pt for compact views, and 720 pt for reading views. Try long names, long titles, empty data, and a wider font.
- [ ] Compare light and dark modes. Check hover, focus, selected, disabled, loading, and error states where applicable.
- [ ] Navigate by keyboard, dismiss the view, and verify the original context is intact. Check VoiceOver labels and reading order.

## References
- [Linear design system · Figma Community](https://www.figma.com/community/file/1222872653732371433/linear-design-system)
- [Linear · A calmer interface](https://linear.app/now/behind-the-latest-design-refresh)
- [Shopify Polaris · Layout and density](https://shopify.dev/docs/apps/design/layout)
- [Shopify Polaris · Accessibility](https://shopify.dev/docs/api/polaris/using-polaris-web-components#accessibility)
