# How Snake looks and works

Guidelines for the four apps and the router page. A new page, setting or
text is checked against them before it is merged.

They come from three platform guides and from what the owner of Snake
decided. Each rule names its source:

- **HIG**: Apple's Human Interface Guidelines
- **M3**: Google's Material 3 (Material You) and Android design guides
- **Win**: Microsoft's design guides for Windows apps and WinUI
- **Snake**: decided for Snake

Where the guides differ, each app follows its own platform (see
[Where the platforms differ](#where-the-platforms-differ)). Names are in
[GLOSSARY.md](GLOSSARY.md), translations in [i18n/README.md](i18n/README.md).

## The idea

A person comes with one of three questions. Every main page answers
one of them; settings and help stand apart.

```
   What is happening?          What should happen?         What do I have?
   Overview, Activity          Policies                    tunnels, routers,
                                                           computers, lists
```

## Structure

1. **One thing has one home.** A thing is made, changed and deleted in one
   place. Other pages show it and link to it. *(Snake)*
2. **Few places at the top.** Three to five on a phone. On a computer
   fewer than eight, or titled groups. [M3][m3-nav], [Win][win-nav],
   [HIG][hig-tab]
3. **No tab called More, and no tab that hides or greys out.** An empty page
   says why it is empty. [HIG][hig-tab]
4. **At most two levels in a sidebar, each group with a short title.**
   [HIG][hig-side]
5. **The same shape everywhere.** Pages have the same names and order in all
   apps and on the router page. What a platform cannot do is left out.
   *(Snake)*
6. **At most six tabs in a window, about five on a phone.** Tabs hold parts
   of one thing. Settings that are decided together stand together.
   [HIG][hig-tabview], [HIG][hig-seg]
7. **No going up and down again for things that belong together.** Link
   them, or show them side by side. [Win][win-nav]
8. **A wide window shows the list and the open item together. A narrow one
   shows one of them.** [Win][win-list], [M3][m3-list], [HIG][hig-split]

## Settings

9. **Only settings are on the settings page.** Rules, lists, notices and
   daily commands stay where they are used. *(Snake)*, [HIG][hig-set],
   [Win][win-set], [M3][m3-set]
10. **Good defaults, few settings.** A new setting says why Snake cannot
    decide it alone. [HIG][hig-set], [Win][win-set]
11. **A setting works at once**, without a Save button. An editor for a whole
    thing (a policy, a tunnel) is saved as a whole. [Win][win-set]
12. **A setting left to the level above says what that is now:** "As the
    folder (on)". Never "Inherit". *(Snake)*
13. **Switches are for on and off, now.** Two to five choices are listed,
    more go in a menu. [Win][win-toggle], [HIG][hig-toggle],
    [Win][win-set]
14. **A setting that cannot be used right now is greyed out**, keeps its
    value and has the reason next to it. What a platform can never do is
    left out. [M3][m3-set], [Win][win-set]

## Editing

15. **The common part first, the rest folded**, under a name that says what
    is inside. A folded part shows what is set in it.
    [HIG][hig-disc], [Win][win-exp]
16. **One sheet or dialog at a time.** Only a short question may stand on
    top. On Windows it is asked inside the open dialog. [HIG][hig-modal],
    [Win][win-dialog]
17. **Closing with changes asks first.** Without changes it just closes.
    *(Snake)*, [HIG][hig-modal]
18. **Choose before typing.** Offer the tunnels, apps and sites Snake
    already knows. [HIG][hig-data]
19. **Check while typing**, and show the problem at the line that has it.
    [HIG][hig-data], [Win][win-dialog]
20. **From what you see to what you want.** Something shown in Activity can
    become a rule there, without copying it to another page. *(Snake)*

## Answers from the app

21. **An action shows its result at once.** If it fails, it goes back and
    says why. *(Snake)*
22. **Say it where it happened.** A state stands beside its thing. A dialog
    is for what needs an answer now. [HIG][hig-feed], [Win][win-dialog]
23. **Ask only before what cannot be undone.** For the rest offer Undo.
    [HIG][hig-alert], [M3][m3-snack]
24. **A button says what it does:** "Delete", not "OK" or "Yes".
    [HIG][hig-alert], [Win][win-dialog]
25. **Never look safer than it is.** When traffic is blocked, goes out
    directly, or the state is not known, the page says exactly that.
    *(Snake)*
26. **Show something at once** and fill it in as it comes.
    [HIG][hig-load]

## Words

27. **One name for one thing**, from the glossary. *(Snake)*,
    [HIG][hig-write]
28. **Short and plain.** Explanations are whole sentences, labels and
    buttons are not. The first line says what a
    setting does when it is on. Long help is folded or behind a link.
    [HIG][hig-write], [Win][win-write]
29. **An error says what happened and what to do**, and blames nobody.
    [HIG][hig-write], [Win][win-write]
30. **To send someone to a setting, give a button**, not a description of the
    way. [HIG][hig-write]
31. **Every text is marked for translation and is in all languages.**
    *(Snake)*

## Look

32. **The system's own controls, colours and type sizes.** On Android the
    person's own colours (dynamic colour). [HIG][hig-color],
    [HIG][hig-type],
    [M3][m3-theme], [Win][win-color], [Win][win-nav]
33. **Colour never says it alone.** A word or symbol is with it. One colour
    has one meaning. [HIG][hig-color], [M3][m3-color]
34. **Easy to read:** contrast at least 4.5:1 for text and 3:1 for symbols.
    Larger text sizes work. [HIG][hig-acc], [M3][m3-acc]
35. **Easy to hit:** normally 44 pt on iPhone and 28 pt on the Mac, at least
    48 dp on Android, the standard control's size on Windows.
    [HIG][hig-acc], [M3][m3-acc]
36. **Nothing works only by swiping, holding or pointing.** A button or menu
    does it too. [HIG][hig-acc], [M3][m3-acc]
37. **Every symbol without a word has a name for screen readers.** Pairing
    icons too, but that name is never shown. [HIG][hig-acc], *(Snake)*

## Privacy

38. **Nothing is looked into because a page was opened.** Contents of traffic
    are shown only after a switch the person turned on. *(Snake)*
39. **Give the smallest right that does the job**, one switch for each, and
    show who has it. *(Snake)*
40. **What came from elsewhere waits for a yes** when it could read or
    redirect traffic. A switch that gives that yes from now on is off at first, says what it
    allows and stays on its device. *(Snake)*

## Where the platforms differ

Our choice for each app, within its platform's guide. This is the goal: the
apps do not follow all of it yet.

| | Mac | iPhone | Android | Windows |
|---|---|---|---|---|
| Top level | sidebar | tab bar | navigation bar, a rail when wide | navigation pane at the left |
| Settings | own window, ⌘, | gear at the top | gear in the top bar | last item, at the bottom of the pane |
| Editor | sheet | full-height sheet | full screen | dialog, or the page itself when long |
| Undo | Edit menu, ⌘Z | message with Undo that stays long enough, and shaking | snackbar with Undo | Undo in the page, until closed |
| Confirm button | right | top right | right | left of Cancel |
| Commands on a row | right-click and "…" | swipe and "…" | hold and "…" | right-click and "…" |

Apple also says not to put important things at the bottom of a Mac sidebar,
because people move windows partly off the screen ([HIG][hig-side]).

## Before merging

- Which question does the page answer, and is this the thing's only home?
- Does it add a tab, a level or a setting? What was tried to avoid it?
- What does it show when it is empty, still loading, off, failed or on an
  older helper?
- Does it work with the keyboard, a screen reader, large text and dark mode?
- Is it the same in the other apps?

## Sources

Read on 2026-12-25. The Windows pages were read as Microsoft publishes them
on GitHub. Google's rules come from developer.android.com and from the
documents of Google's Material library for Android. The site m3.material.io
itself was not read.

[hig-tab]: https://developer.apple.com/design/human-interface-guidelines/tab-bars
[hig-side]: https://developer.apple.com/design/human-interface-guidelines/sidebars
[hig-tabview]: https://developer.apple.com/design/human-interface-guidelines/tab-views
[hig-seg]: https://developer.apple.com/design/human-interface-guidelines/segmented-controls
[hig-split]: https://developer.apple.com/design/human-interface-guidelines/split-views
[hig-set]: https://developer.apple.com/design/human-interface-guidelines/settings
[hig-toggle]: https://developer.apple.com/design/human-interface-guidelines/toggles
[hig-disc]: https://developer.apple.com/design/human-interface-guidelines/disclosure-controls
[hig-modal]: https://developer.apple.com/design/human-interface-guidelines/modality
[hig-data]: https://developer.apple.com/design/human-interface-guidelines/entering-data
[hig-feed]: https://developer.apple.com/design/human-interface-guidelines/feedback
[hig-alert]: https://developer.apple.com/design/human-interface-guidelines/alerts
[hig-load]: https://developer.apple.com/design/human-interface-guidelines/loading
[hig-write]: https://developer.apple.com/design/human-interface-guidelines/writing
[hig-color]: https://developer.apple.com/design/human-interface-guidelines/color
[hig-type]: https://developer.apple.com/design/human-interface-guidelines/typography
[hig-acc]: https://developer.apple.com/design/human-interface-guidelines/accessibility
[m3-nav]: https://developer.android.com/develop/ui/compose/components/navigation-bar
[m3-list]: https://developer.android.com/develop/ui/compose/layouts/adaptive/list-detail
[m3-set]: https://developer.android.com/design/ui/mobile/guides/patterns/settings
[m3-snack]: https://developer.android.com/develop/ui/compose/components/snackbar
[m3-theme]: https://developer.android.com/develop/ui/compose/designsystems/material3
[m3-color]: https://developer.android.com/design/ui/mobile/guides/styles/color
[m3-acc]: https://developer.android.com/design/ui/mobile/guides/foundations/accessibility
[win-nav]: https://github.com/MicrosoftDocs/windows-dev-docs/blob/docs/hub/apps/design/basics/navigation-basics.md
[win-list]: https://github.com/MicrosoftDocs/windows-dev-docs/blob/docs/hub/apps/develop/ui/controls/list-details.md
[win-set]: https://github.com/MicrosoftDocs/windows-dev-docs/blob/docs/hub/apps/design/app-settings/guidelines-for-app-settings.md
[win-toggle]: https://github.com/MicrosoftDocs/windows-dev-docs/blob/docs/hub/apps/develop/ui/controls/toggles.md
[win-exp]: https://github.com/MicrosoftDocs/windows-dev-docs/blob/docs/hub/apps/develop/ui/controls/expander.md
[win-dialog]: https://github.com/MicrosoftDocs/windows-dev-docs/blob/docs/hub/apps/develop/ui/controls/dialogs-and-flyouts/dialogs.md
[win-color]: https://github.com/MicrosoftDocs/windows-dev-docs/blob/docs/hub/apps/design/signature-experiences/color.md
[win-write]: https://github.com/MicrosoftDocs/windows-dev-docs/blob/docs/hub/apps/design/style/writing-style.md
