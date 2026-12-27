# Nora Desktop design

Nora is an AppKit utility with a sidebar, a unified system toolbar and task screens.

## Surfaces and color

Use the theme roles in `DesignSystem.swift`. The default dark canvas is graphite, with a slightly lighter matte card. The light canvas is neutral gray, with white cards. Use the Nora red accent for the primary action, selection and focus. Resolve the accent and its foreground together. Custom user backgrounds and colors continue to use the existing appearance settings.

Apply native Liquid Glass to navigation and floating controls on macOS 26 and later. Use `NSVisualEffectView` on older supported systems. Reduce Transparency, Increase Contrast and the glass preference select a solid surface. Keep lists, forms and documents matte.

## Layout and interaction

Use a 24 pt content inset and 8 or 16 pt gaps as the starting point. Controls use an 8 pt radius, cards 12 pt and grouped floating surfaces 20 pt. Use system SF for title, section heading, body and captions. Use tabular digits for changing values and system monospace for code and JSON.

Prefer a single primary action. Keep related secondary commands in a compact toolbar or menu. Use AppKit controls for keyboard navigation, VoiceOver and field editing. Give custom controls accessible names and visible keyboard focus. New transitions use 0.18 s and respect Reduce Motion.

## Compatibility

The app targets macOS 12 and the widget targets macOS 14. The redesign uses the existing build, signing and release scripts. Network transport, chat archive, avatar JSON and credential storage use their existing formats.
