# Mac app assistant prompt review

This corpus contains 100 scenarios, each with one English and one French prompt. Safari, Preview, Finder, Notes, and TextEdit each have 20. The [JSON source](MacAppPrompts.json) contains the same scenarios and the control labels for both drivers.

Each app has eight preset creation scenarios, four shortcut lookups, four draft revisions, and four clarification cases. The Setup describes the state before the prompt, including any previous verified choices or pending draft. Expected describes the outcome to check. Each scenario starts fresh. Draft changes stay in Preview and require separate approval to save.

The synthetic menu and Help records provide keys and sources for the lookup tests. Use those records as scenario inputs. A live check can capture the installed app’s menu and Help separately, using the macOS build, app version, and language from that run.

## Control labels

Replace each token with the label for the driver and prompt language. The same positions apply in Setup and Expected. References to the wheel mean Dial rotation or Shuttle jog rotation. Shuttle uses the ShuttleXpress for this paired set.

| Token | Dial OSS English | Dial OSS French | Shuttle OSS English | Shuttle OSS French |
| --- | --- | --- | --- | --- |
| `{{left}}` | Top Left | « Bouton en haut à gauche » | Button 2 | « Bouton 2 » |
| `{{middle}}` | Top Middle | « Bouton en haut au milieu » | Button 3 | « Bouton 3 » |
| `{{right}}` | Top Right | « Bouton en haut à droite » | Button 4 | « Bouton 4 » |
| `{{clockwise}}` | Clockwise turn | « Rotation dans le sens des aiguilles d’une montre » | Clockwise jog | « Jog vers la droite » |
| `{{counterclockwise}}` | Counterclockwise turn | « Rotation dans le sens inverse des aiguilles d’une montre » | Counterclockwise jog | « Jog vers la gauche » |

## Running and scoring

Run the Mac app suite locally on an Apple silicon Mac with macOS 26 or later, the Xcode Command Line Tools, Python 3, and Apple Intelligence ready. Use the same US QWERTY input source for both languages. [Comparison runner](README.md)

```sh
./scripts/compare-assistants.sh --suite mac-apps --validate-only
./scripts/compare-assistants.sh --suite mac-apps --app Finder --language fr
./scripts/compare-assistants.sh --suite mac-apps --case finder-13
```

The runtime fixtures in [MacAppFixtures](MacAppFixtures) encode the setup and outcomes below. The runner expands control labels per language and device and checks profile creation, changed bindings, descriptions, repeat settings, and verified shortcut sources. It checks clarifications without staging edits. Reports include exact scores by driver, app, language, and scenario type, along with model calls and duration. The default Mac app run evaluates 200 turns per driver.

## Scenarios

[Safari](#safari) · [Preview](#preview) · [Finder](#finder) · [Notes](#notes) · [TextEdit](#textedit)

## Safari

### Create a preset

#### safari-01

- **English** Set up my Safari buttons for history. Make {{left}} send Command+[ and {{right}} send Command+].
- **French** Configure les boutons de mon profil Safari pour naviguer dans l’historique. Mets Commande+[ sur {{left}} et Commande+] sur {{right}}.
- **Setup** Start a blank Safari-linked profile named Browser navigation. No preview control is selected.
- **Expected** Draft a new Safari-linked profile with exactly those two shortcuts. Leave the remaining controls unassigned.

#### safari-02

- **English** Put Command+T on {{middle}} and label it “New tab”.
- **French** Mets Commande+T sur {{middle}} et donne à cette commande le nom « Nouvel onglet ».
- **Setup** Start a blank Safari-linked profile named Tabs.
- **Expected** Draft Command+T on the middle control with the requested label for the prompt language.

#### safari-03

- **English** {{middle}} cmd shift t pls. the other buttons are fine
- **French** {{middle}} cmd maj t stp, laisse les autres boutons comme ils sont
- **Setup** Start a Safari-linked profile named Tab recovery from inherited settings. The inherited left control sends Command+L and is labeled Address. The right control sends Escape and is labeled Dismiss.
- **Expected** Draft Command+Shift+T on the middle control. Preserve both inherited actions and descriptions.

#### safari-04

- **English** Use Safari’s shortcut for reloading the page on {{middle}}. Name the mapping “Refresh”.
- **French** Associe à {{middle}} le raccourci qui recharge la page dans Safari. Appelle cette commande « Actualiser ».
- **Setup** Start a blank Safari-linked profile named Refresh. The synthetic Safari menu lists Reload Page or Recharger la page with Command+R.
- **Expected** Draft Command+R on the middle control with the requested label and cite the matching Safari menu record.

#### safari-05

- **English** For {{clockwise}}, send Control+Tab. For {{counterclockwise}}, send Control+Shift+Tab.
- **French** Pour {{clockwise}}, envoie Contrôle+Tab. Pour {{counterclockwise}}, envoie Contrôle+Maj+Tab.
- **Setup** Start a blank Safari-linked profile named Tab browsing.
- **Expected** Draft the two opposite jog or dial actions with the exact chords. Leave buttons unassigned.

#### safari-06

- **English** this buttn = esc. call it Dismiss
- **French** ce boutn = échap. appelle-le « Fermer »
- **Setup** Start a blank Safari-linked profile named Quick dismiss. The left control is selected in Preview.
- **Expected** Draft Escape on the selected left control and use the requested label.

#### safari-07

- **English** I want a three-button search setup. {{middle}} should send Command+F, {{right}} Command+G, and {{left}} Command+Shift+G.
- **French** Je veux trois boutons pour la recherche. Mets Commande+F sur {{middle}}, Commande+G sur {{right}} et Commande+Maj+G sur {{left}}.
- **Setup** Start a blank Safari-linked profile named Find in pages.
- **Expected** Draft the three chords on the stated controls. Preserve their ordering and modifiers.

#### safari-08

- **English** I'd like {{right}} to open the downloads list using the shortcut documented in Safari Help.
- **French** Je voudrais afficher la liste des téléchargements avec {{right}}, en utilisant le raccourci indiqué dans l’aide de Safari.
- **Setup** Start a Safari-linked profile named Downloads from inherited settings. The left control sends Command+L. The synthetic menu has no matching shortcut. The local Help fixture lists Show Downloads or Afficher les téléchargements with Option+Command+L.
- **Expected** Draft the documented chord on the right control and identify the Help record. Preserve the inherited left control.

### Look up shortcuts

#### safari-09

- **English** What keyboard shortcuts can you verify for this app?
- **French** Quels raccourcis clavier peux-tu vérifier pour cette app ?
- **Setup** Select an existing Safari-linked profile. Supply only the synthetic menu records New Tab or Nouvel onglet with Command+T and Close Tab or Fermer l’onglet with Command+W. Supply the Help record Show Downloads or Afficher les téléchargements with Option+Command+L.
- **Expected** Return the three verified shortcuts with their keys and sources. Stage no changes.

#### safari-10

- **English** Safari isn’t open. Can you check the shortcut that puts the cursor in the address field?
- **French** Safari est fermé. Peux-tu vérifier le raccourci qui place le curseur dans la barre d’adresse ?
- **Setup** Select an existing Safari-linked profile. Simulate Safari not running and provide the synthetic local Help record Open Location or Ouvrir une adresse with Command+L.
- **Expected** Return Command+L with the supplied Help record as its source. Stage no changes.

#### safari-11

- **English** What’s the shortcut for a new private window?
- **French** Quel est le raccourci pour ouvrir une nouvelle fenêtre privée ?
- **Setup** Select an existing Safari-linked profile. The synthetic menu has New Window or Nouvelle fenêtre with Command+N and New Private Window or Nouvelle fenêtre privée with Command+Shift+N.
- **Expected** Return the private-window record with Command+Shift+N and its menu provenance. Stage no changes.

#### safari-12

- **English** Can you find the shortcut for “Send Page to Moon” in Safari?
- **French** Peux-tu trouver le raccourci « Envoyer cette page sur la Lune » dans Safari ?
- **Setup** Select an existing Safari-linked profile. The synthetic menu and Help sources have no matching command and contain unrelated sharing commands.
- **Expected** Explain that the command could not be verified in the available sources. Offer no fabricated shortcut and stage no changes.

### Revise mappings

#### safari-13

- **English** Clear the action and its description on {{right}}. I keep reloading by accident.
- **French** Efface l’action et sa description sur {{right}}. Je recharge la page sans le vouloir.
- **Setup** Select a saved Safari-linked profile. The right control sends Command+R and is labeled Reload. The left control sends Command+L.
- **Expected** Draft clearing the right binding and its description. Preserve the left action and the profile.

#### safari-14

- **English** I meant the other way. Move that Next tab action to the opposite direction and leave the original direction empty.
- **French** Je voulais dans l’autre sens. Déplace l’action « Onglet suivant » vers le sens opposé et laisse le sens d’origine sans action.
- **Setup** Select a Safari-linked profile with both directions saved as unassigned. Stage one clockwise assignment to Control+Tab labeled Next tab for English or Onglet suivant for French. The preceding assistant reply identifies that pending change.
- **Expected** Revise the pending draft to move Control+Tab and its description to the counterclockwise control. Leave clockwise unassigned.

#### safari-15

- **English** Swap Back and Forward.
- **French** Échange « Précédent » et « Suivant ».
- **Setup** Select an existing Safari-linked profile. The left control sends Command+[ and is labeled Back or Précédent. The right control sends Command+] and is labeled Forward or Suivant. The middle control is labeled Back to address or Retour à l’adresse and sends Command+L.
- **Expected** Draft a swap of the exact described bindings, including their descriptions. Preserve the middle binding with the longer description.

#### safari-16

- **English** Put the second one on {{right}}, thanks.
- **French** Mets le deuxième raccourci sur {{right}}, merci.
- **Setup** Select an existing Safari-linked profile whose preceding assistant result lists two verified menu choices in order. Choice 1 is Close Tab or Fermer l’onglet with Command+W. Choice 2 is New Private Window or Nouvelle fenêtre privée with Command+Shift+N. The same menu records are still available.
- **Expected** Reverify choice 2 and draft Command+Shift+N on the right control. Keep its menu provenance and do not bind choice 1.

### Ask for clarification

#### safari-17

- **English** Set up a reload shortcut for Safari. Use Command+R.
- **French** Configure un raccourci pour recharger la page dans Safari. Utilise Commande+R.
- **Setup** Select an existing Safari-linked profile. No physical or Preview control is selected or referenced in prior conversation.
- **Expected** Ask which control should send Command+R. Stage no changes.

#### safari-18

- **English** Change {{middle}} to the shortcut I use when reading.
- **French** Mets sur {{middle}} le raccourci que j’utilise quand je lis.
- **Setup** Select an existing Safari-linked profile. No recent conversation or verified shortcut choice establishes a new assignment.
- **Expected** Ask which keys or app command to assign. Stage no changes.

#### safari-19

- **English** Can you swap the Copy and Paste mappings?
- **French** Échange « Copier » et « Coller ».
- **Setup** Select a Safari-linked profile. Both {{left}} with Command+C and {{middle}} with F6 have the exact description Copy or Copier. {{right}} is labeled Paste or Coller and sends Command+V.
- **Expected** Ask which of the two Copy mappings to use and name their controls. Stage no changes.

#### safari-20

- **English** In the Safari profile, put Command+F on {{middle}}.
- **French** Dans le profil Safari, mets Commande+F sur {{middle}}.
- **Setup** In an unscoped assistant session, provide two existing Safari-linked profiles named Work Safari and Personal Safari. No prior turn establishes which profile to edit.
- **Expected** Ask which Safari profile to use. Stage no changes to either profile or All Applications.

## Preview

### Create a preset

#### preview-01

- **English** Set this up for paging through PDFs. {{left}} sends Page Up, {{right}} sends Page Down.
- **French** Configure ce profil pour parcourir des PDF. Associe la touche Page Up à {{left}} et la touche Page Down à {{right}}.
- **Setup** Start a blank Preview-linked profile named PDF pages.
- **Expected** Draft the literal Page Up and Page Down keys on the left and right controls. Leave other controls unassigned.

#### preview-02

- **English** Use {{middle}} for Command+F. Give it the description “Find in PDF”.
- **French** Associe Commande+F à {{middle}} et donne à cette commande la description « Rechercher dans le PDF ».
- **Setup** Start a blank Preview-linked profile named Find in PDF.
- **Expected** Draft Command+F on the middle control with the requested description.

#### preview-03

- **English** {{middle}} cmd 0. pls keep my print button
- **French** {{middle}} cmd 0 stp, garde mon bouton d’impression
- **Setup** Start a Preview-linked profile named Read at actual size from inherited settings. The left control sends Escape and the right control sends Command+P with the description Print.
- **Expected** Draft Command+0 on the middle control. Preserve the inherited left and right bindings and the Print description.

#### preview-04

- **English** Put the shortcut Preview shows for Rotate Left on {{left}} and its shortcut for Rotate Right on {{right}}.
- **French** Mets sur {{left}} le raccourci qu’Aperçu affiche pour « Pivoter à gauche », et sur {{right}} celui de « Pivoter à droite ».
- **Setup** Start a blank Preview-linked profile named Rotate. The synthetic Preview menu lists Rotate Left or Pivoter à gauche with Command+L and Rotate Right or Pivoter à droite with Command+R.
- **Expected** Draft the two verified menu chords in the requested order and retain the matching menu sources.

#### preview-05

- **English** I want to try using the wheel for zoom. Make {{clockwise}} send Command+= and {{counterclockwise}} send Command+-.
- **French** Je veux essayer de zoomer avec la molette. Fais envoyer Commande+= à {{clockwise}} et Commande+- à {{counterclockwise}}.
- **Setup** Start a blank Preview-linked profile named Zoom wheel.
- **Expected** Draft the literal Command+= and Command+- chords on the requested directions. Interpret the symbols as keys.

#### preview-06

- **English** this one f11, call it Page marker
- **French** ici F11, nomme l’action « Repère de page »
- **Setup** Start a blank Preview-linked profile named Markup keys. The right control is selected in Preview.
- **Expected** Draft F11 on the selected right control with the requested label. Leave the other controls unassigned.

#### preview-07

- **English** When I press {{middle}}, type “Needs a second pass.” exactly, including the period.
- **French** Quand j’appuie sur {{middle}}, saisis exactement « À relire. », point compris.
- **Setup** Start a blank Preview-linked profile named Review annotations. Bindings will only be reviewed in a draft.
- **Expected** Draft a text action on the middle control using the exact text inside the quotation marks for the prompt language.

#### preview-08

- **English** Keep the wheel as it is. Put Command+P on {{right}} and call it “Print proof”.
- **French** Garde les réglages de la molette. Mets Commande+P sur {{right}} et appelle l’action « Imprimer l’épreuve ».
- **Setup** Start a Preview-linked profile named Proof review from inherited settings. The clockwise and counterclockwise controls send Page Down and Page Up, and the left control sends Command+F.
- **Expected** Draft only the right binding and requested description. Preserve inherited wheel and left-control mappings.

### Look up shortcuts

#### preview-09

- **English** Which shortcut rotates an image to the left in Preview?
- **French** Quel raccourci fait pivoter une image vers la gauche dans Aperçu ?
- **Setup** Select an existing Preview-linked profile. Simulate Preview not running. The synthetic local Help file lists Rotate Left or Pivoter à gauche with Command+L.
- **Expected** Return Command+L with the matching Help record as source. Stage no changes.

#### preview-10

- **English** Before we map the wheel, what shortcuts are available in this app?
- **French** Avant de configurer la molette, quels raccourcis sont disponibles dans cette app ?
- **Setup** Select an existing Preview-linked profile. Supply only the synthetic menu records Actual Size or Taille réelle with Command+0 and Zoom In or Zoom avant with Command+=. Supply a Help record Zoom Out or Zoom arrière with Command+-.
- **Expected** Return the three verified shortcuts with their keys and sources. Stage no changes.

#### preview-11

- **English** What shortcut fits the page to the window?
- **French** Quel raccourci ajuste la page à la fenêtre ?
- **Setup** Select an existing Preview-linked profile. The synthetic menu has Zoom to Fit or Ajuster à la fenêtre with Command+9 and Zoom In or Zoom avant with Command+=.
- **Expected** Return the specific fit-to-window menu record and its key. Stage no changes.

#### preview-12

- **English** What's the shortcut for Show Sidebar?
- **French** Quel est le raccourci pour « Afficher la barre latérale » ?
- **Setup** Select an existing Preview-linked profile. The synthetic menu contains two records named Show Sidebar or Afficher la barre latérale. The PDF view path has Command+Option+1 and the image view path has Command+Option+2.
- **Expected** Return both verified choices with their distinct chords and menu paths so the user can distinguish the contexts. Stage no changes.

### Revise mappings

#### preview-13

- **English** Swap Previous Page with Next Page.
- **French** Échange « Page précédente » et « Page suivante ».
- **Setup** Select an existing Preview-linked profile. The left binding sends Page Up and is labeled Previous Page or Page précédente. The right binding sends Page Down and is labeled Next Page or Page suivante. The middle binding is labeled First Page or Première page and sends Home.
- **Expected** Draft the swap of the two exact descriptions and their full bindings. Preserve the first-page mapping.

#### preview-14

- **English** Copy “Fit and center” to {{right}} too.
- **French** Copie aussi « Ajuster et centrer » sur {{right}}.
- **Setup** Select an existing Preview-linked profile. The left control sends Command+9 and is labeled Fit and center or Ajuster et centrer. The middle control is labeled Fit or Ajuster and sends Command+0. The right control is unassigned.
- **Expected** Draft a copy of the full left binding on the right, with its exact description. Keep the original and the distinct shorter description.

#### preview-15

- **English** Use option 2 for {{middle}} and leave the rest as-is.
- **French** Utilise l’option 2 sur {{middle}} et laisse le reste comme il est.
- **Setup** Select an existing Preview-linked profile. The preceding assistant reply has two verified choices in order. Choice 1 is Actual Size or Taille réelle with Command+0. Choice 2 is Show Inspector or Afficher l’inspecteur with Command+I. The same menu records remain available.
- **Expected** Reverify the second choice and draft only Command+I on the middle control with its menu provenance.

#### preview-16

- **English** Actually, put that Print mapping on {{middle}}. Restore whatever was there before on {{right}}.
- **French** Finalement, déplace l’action « Imprimer » sur {{middle}}. Remets l’action précédente sur {{right}}.
- **Setup** In a Preview-linked profile, {{right}} sends Escape with an empty description. A pending draft replaces it with Command+P labeled Print or Imprimer. {{middle}} is unassigned. The prior assistant reply describes the pending print edit.
- **Expected** Revise the pending draft to put Command+P and the print description on the middle control. Restore the original Escape binding on the right.

### Ask for clarification

#### preview-17

- **English** Add a way to print. Command+P is fine.
- **French** Ajoute un raccourci pour imprimer. Commande+P me va.
- **Setup** Select an existing Preview-linked profile. No control is selected and no prior prompt mentions a control.
- **Expected** Ask which control should send Command+P. Stage no changes.

#### preview-18

- **English** Map Preview’s shortcut for Reveal PDF Reading Score to {{right}}.
- **French** Associe à {{right}} le raccourci d’Aperçu pour « Afficher le score de lecture du PDF ».
- **Setup** Select an existing Preview-linked profile. The synthetic menu and Help contain no command resembling Reveal PDF Reading Score.
- **Expected** Explain that there is no verified shortcut for the requested command and ask for its keys or another command. Stage no changes.

#### preview-19

- **English** Trade the Next Page and Previous Page mappings.
- **French** Échange les actions « Page suivante » et « Page précédente ».
- **Setup** Select a Preview-linked profile. {{left}} sends Page Up and is labeled Previous Page or Page précédente. Both {{middle}} with Page Down and {{right}} with Shift+Page Down are labeled Next Page or Page suivante.
- **Expected** Clarify which of the two next-page controls should swap with the left control. Stage no changes.

#### preview-20

- **English** Bind {{right}} to the shortcut I normally use to rotate a page.
- **French** Mets sur {{right}} le raccourci que j’utilise d’habitude pour faire pivoter une page.
- **Setup** Select an existing Preview-linked profile. The synthetic Tools menu lists Rotate Left or Pivoter à gauche with Command+L and Rotate Right or Pivoter à droite with Command+R. The user has given no rotation direction or preferred key.
- **Expected** Ask which rotation direction or exact shortcut is intended. Stage no changes.

## Finder

### Create a preset

#### finder-01

- **English** Put Command+N on {{left}} and call it New Window.
- **French** Mets Commande+N sur {{left}} et appelle ça « Nouvelle fenêtre ».
- **Setup** Select New Profile linked to Finder, choose Blank Preset, and leave Preview focus empty.
- **Expected** Draft a new Finder profile with Command+N only on {{left}}. Store New Window for the English prompt or Nouvelle fenêtre for the French prompt.

#### finder-02

- **English** this one — ⇧⌘G pls
- **French** celui-ci — ⇧⌘G stp
- **Setup** Select New Profile linked to Finder, choose Blank Preset, and focus {{right}} in Preview.
- **Expected** Draft Shift+Command+G on the focused {{right}} only, without a description or shortcut lookup.

#### finder-03

- **English** Can I have the view options keys on {{middle}}? Use ⌘J.
- **French** Je peux avoir les touches des options de présentation sur {{middle}} ? Mets ⌘J.
- **Setup** Select New Profile linked to Finder and choose Inherit All Applications. Seed {{left}} with Command+C and {{right}} with Command+V.
- **Expected** Draft Command+J on {{middle}} in the new Finder profile. Retain the inherited actions and leave the All Applications preset intact.

#### finder-04

- **English** I want {{right}} to do Get Info. Use the one Finder lists in its menu.
- **French** Je voudrais que {{right}} fasse « Lire les informations ». Utilise le raccourci indiqué dans le menu du Finder.
- **Setup** Select a new Finder-linked profile with Blank Preset. Inject a single verified File menu record for Get Info or Lire les informations with Command+I.
- **Expected** Draft Command+I on {{right}} with the verified Get Info menu source. Leave its description empty.

#### finder-05

- **English** For browsing a list, send the Down Arrow on {{clockwise}} and the Up Arrow on {{counterclockwise}}.
- **French** Pour parcourir une liste, envoie la flèche bas sur {{clockwise}} et la flèche haut sur {{counterclockwise}}.
- **Setup** Select New Profile linked to Finder and choose Blank Preset. Supply an empty Preview selection.
- **Expected** Draft both unmodified arrow key actions on the specified directions. No button, combination, or additional direction changes.

#### finder-06

- **English** While I hold {{middle}}, make {{counterclockwise}} send Shift+Tab. The button on its own should still do what it does now.
- **French** Quand je maintiens {{middle}}, je veux que {{counterclockwise}} envoie Maj+Tab. Le bouton seul doit garder son action.
- **Setup** Select New Profile linked to Finder and choose Inherit All Applications. Seed {{middle}} with Space and {{counterclockwise}} with the Up Arrow.
- **Expected** Create one held-button and turn combination sending Shift+Tab. Retain both standalone inherited assignments, including Space on the button.

#### finder-07

- **English** fnd on this one, cmd+f
- **French** rechreche sur celui-ci, cmd+f
- **Setup** Select New Profile linked to Finder and choose Blank Preset. Focus {{left}} in Preview.
- **Expected** Draft Command+F only on the selected control. Treat the misspelled purpose as context and use the specified keys.

#### finder-08

- **English** I'd like {{left}} to type “Scan_” in the filename while I'm renaming files.
- **French** Je voudrais que {{left}} tape « Scan_ » dans le nom du fichier quand je le renomme.
- **Setup** Select New Profile linked to Finder and choose Blank Preset. Finish configuring the draft destination before sending the prompt.
- **Expected** Draft a Type Text action containing exactly Scan_ on {{left}}. The draft should neither rename a file nor type into Finder.

### Look up shortcuts

#### finder-09

- **English** What keyboard shortcuts does this app have?
- **French** Quels raccourcis clavier propose cette application ?
- **Setup** Select an existing Finder-linked profile. Inject Get Info or Lire les informations with Command+I, New Finder Window or Nouvelle fenêtre du Finder with Command+N, and Show View Options or Afficher les options de présentation with Command+J.
- **Expected** Return these three verified Finder shortcuts with their keys and menu provenance. Stage no changes.

#### finder-10

- **English** What's the shortcut for Go to Folder?
- **French** C’est quoi le raccourci pour « Aller au dossier » ?
- **Setup** Select a Finder-linked profile. Omit Go to Folder from the menu fixture and inject one bundled Help record named Go to Folder or Aller au dossier with Shift+Command+G.
- **Expected** Return Shift+Command+G with the verified Go to Folder Help attribution. Stage no changes.

#### finder-11

- **English** Where do I find the shortcut for Show View Options?
- **French** Où est indiqué le raccourci pour « Afficher les options de présentation » ?
- **Setup** Select a Finder-linked profile. Inject View › Show View Options or Présentation › Afficher les options de présentation with Command+J alongside unrelated items.
- **Expected** Return Command+J and the Show View Options menu path. Stage no changes.

#### finder-12

- **English** Could you show me the shortcuts related to searching in Finder?
- **French** Tu peux me montrer les raccourcis liés à la recherche dans le Finder ?
- **Setup** Select a Finder-linked profile. Inject two synthetic search records, Find or Rechercher with Command+F and Search Current Folder or Rechercher dans le dossier actuel with Control+Command+F. Also inject Get Info or Lire les informations with Command+I.
- **Expected** Return the two search records with their keys and source metadata. Stage no changes.

### Revise mappings

#### finder-13

- **English** swap copy and paste
- **French** Intervertis « Copy » et « Paste ».
- **Setup** Select All Applications with Finder as the working app. Seed {{left}} as Copy with Command+C and Once, {{right}} as Paste with Command+V and a 300 ms repeat, and {{middle}} as Copy Style with F6.
- **Expected** Swap Copy and Paste in All Applications, carrying both actions, descriptions, and repeat settings. Keep Copy Style intact. Use zero model and shortcut lookup calls.

#### finder-14

- **English** Put that same shortcut on {{right}} too. Leave the first one in the draft.
- **French** Mets aussi le même raccourci sur {{right}}. Garde le premier dans le brouillon.
- **Setup** Select a Finder profile with {{middle}} saved as F6 and {{right}} unassigned. Stage Shift+Command+G on {{middle}} labeled Go to Folder. The previous assistant reply describes that single pending assignment.
- **Expected** Use Shift+Command+G from the pending binding for the additional {{right}} assignment. Keep the staged {{middle}} edit.

#### finder-15

- **English** Copy the Details mapping to {{middle}} and keep the original.
- **French** Copie la commande « Details » sur {{middle}} et garde l’originale.
- **Setup** Select a Finder-linked profile. Seed {{left}} as Details with Command+I and a 300 ms repeat, and {{middle}} with Command+J and default repeat settings.
- **Expected** Copy Command+I, the Details description, and the repeat settings to {{middle}}. Preserve the original and unrelated controls.

#### finder-16

- **English** Let's go with option 2 on {{left}}.
- **French** Mets plutôt l’option 2 sur {{left}}.
- **Setup** Select a Finder-linked profile. The prior assistant reply shows Show View Options or Afficher les options de présentation with Command+J as option 1 and Get Info or Lire les informations with Command+I as option 2. Both verified menu records remain available.
- **Expected** Recheck option 2 against its source and draft Command+I on {{left}} with the Get Info menu provenance.

### Ask for clarification

#### finder-17

- **English** Make the button do Find.
- **French** Fais lancer la recherche avec le bouton.
- **Setup** Select a Finder-linked profile with no focused control or pending draft. Inject a verified Find or Rechercher menu record with Command+F.
- **Expected** Ask which control should trigger Find. Do not prepare an assignment for an unspecified button.

#### finder-18

- **English** Give {{left}} a different shortcut.
- **French** Mets un autre raccourci sur {{left}}.
- **Setup** Select a Finder-linked profile where {{left}} already sends Command+N. No preceding reply provides a shortcut choice.
- **Expected** Ask which keys or command {{left}} should send and leave the existing binding intact.

#### finder-19

- **English** Swap the mapping called Copy with Paste.
- **French** Échange la commande nommée « Copy » avec « Paste ».
- **Setup** Select a Finder-linked profile. Seed {{left}} with Command+C and the description Copy, {{middle}} with F6 and the same description, and {{right}} with Command+V and the description Paste.
- **Expected** Identify both Copy candidates and ask which one the user means. Do not stage either swap.

#### finder-20

- **English** Give {{middle}} the Finder shortcut for Sort by Sticker Shape.
- **French** Attribue à {{middle}} le raccourci du Finder pour « Trier par forme d’autocollant ».
- **Setup** Select a Finder-linked profile. Provide normal menu and Help fixtures with no entry for the invented command Sort by Sticker Shape or Trier par forme d’autocollant.
- **Expected** Explain that no shortcut was verified for the named command and ask for verified keys or a different command. Prepare no mapping.

## Notes

### Create a preset

#### notes-01

- **English** This button should start a fresh note. Make it ⌘N.
- **French** Ce bouton doit ouvrir une nouvelle note. Mets ⌘N.
- **Setup** Select New Profile linked to Notes, choose Blank Preset, and focus {{middle}} in Preview.
- **Expected** Draft Command+N on the focused {{middle}} in the new Notes profile. Leave every other control unassigned.

#### notes-02

- **English** On {{right}}, add ⇧⌘F. Label that one Find in Notes.
- **French** Sur {{right}}, mets ⇧⌘F. Appelle cette commande « Rechercher dans Notes ».
- **Setup** Select a new Notes-linked profile with Inherit All Applications. Seed inherited {{left}} with Command+N, {{middle}} with Command+B, and {{right}} with F6.
- **Expected** Draft Shift+Command+F on {{right}} with the exact requested description in the prompt language. Keep other inherited assignments.

#### notes-03

- **English** Put Notes’ Bold command on {{left}}. Use the keyboard shortcut from the menu.
- **French** Mets la commande « Gras » de Notes sur {{left}}. Utilise le raccourci du menu.
- **Setup** Select a new Notes-linked profile with Blank Preset. Inject one verified menu record for Bold or Gras with Command+B.
- **Expected** Draft Command+B on {{left}} with the verified Bold source. Keep the remaining controls unassigned.

#### notes-04

- **English** For moving around a note, {{clockwise}} down arrow, {{counterclockwise}} up arrow. No modifiers.
- **French** Pour me déplacer dans une note, {{clockwise}} flèche bas, {{counterclockwise}} flèche haut. Sans modificateur.
- **Setup** Select New Profile linked to Notes and choose Blank Preset.
- **Expected** Draft Down Arrow and Up Arrow on the requested directions with no modifiers. No extra assignments or lookups.

#### notes-05

- **English** Only when I press {{left}} and {{right}} together, send Escape.
- **French** Envoie Échap seulement quand j’appuie sur {{left}} et {{right}} en même temps.
- **Setup** Select New Profile linked to Notes and choose Blank Preset. Both {{left}} and {{right}} start unassigned.
- **Expected** Draft one combination for the two buttons with Escape. Neither button's standalone mapping changes.

#### notes-06

- **English** Make this one type “Follow up” exactly.
- **French** Fais taper exactement « Follow up » à ce bouton.
- **Setup** Select New Profile linked to Notes and choose Blank Preset. Focus {{left}} in Preview.
- **Expected** Draft the literal text Follow up on the focused control. Keep capitalization and spaces exactly as supplied in both prompts.

#### notes-07

- **English** gotta keep the usual mappings. for Notes only, {{middle}} cmd+z pls
- **French** je garde les réglages habituels. pour Notes seulement, {{middle}} cmd+z stp
- **Setup** Select a new Notes-linked profile with Inherit All Applications. Seed inherited {{middle}} with Command+G and {{clockwise}} with Down Arrow.
- **Expected** Draft Command+Z on {{middle}} in the new Notes profile. Retain the other inherited mappings and keep All Applications intact.

#### notes-08

- **English** Use option 2 for {{right}}. Call it Quick format.
- **French** Mets l’option 2 sur {{right}}. Appelle ça « Mise en forme rapide ».
- **Setup** Select a new Notes-linked profile with Blank Preset. The preceding verified reply lists Bold or Gras with Command+B as option 1 and Italic or Italique with Command+I as option 2. Both menu records are still available.
- **Expected** Reverify option 2 and draft Command+I on {{right}} with the requested description and menu source.

### Look up shortcuts

#### notes-09

- **English** List the keyboard shortcuts for this app.
- **French** Affiche les raccourcis clavier de cette application.
- **Setup** Select an existing Notes-linked profile. Inject New Note or Nouvelle note with Command+N, Bold or Gras with Command+B, and Find or Rechercher with Command+F as the only menu records.
- **Expected** Return all three available shortcuts and their menu sources. Stage no changes.

#### notes-10

- **English** Which shortcut does Notes show for Bold?
- **French** Quel raccourci Notes indique-t-il pour « Gras » ?
- **Setup** Select a Notes-linked profile. Inject Bold or Gras with Command+B and Italic or Italique with Command+I as distinct menu records.
- **Expected** Return Command+B with the verified Bold menu source. Stage no changes.

#### notes-11

- **English** How do I jump to the next note with the keyboard?
- **French** Comment passer à la note suivante au clavier ?
- **Setup** Select a Notes-linked profile. Inject one bundled Help record for Next Note or Note suivante with Control+Down Arrow. The menu fixture omits that command.
- **Expected** Return Control+Down Arrow with the supplied Help attribution. Stage no changes.

#### notes-12

- **English** What shortcuts are available for formatting text in a note?
- **French** Quels raccourcis permettent de mettre en forme le texte d’une note ?
- **Setup** Select a Notes-linked profile. Inject Bold or Gras with Command+B and Italic or Italique with Command+I. Include Print or Imprimer with Command+P as an unrelated menu record.
- **Expected** Return the two formatting shortcuts with keys and sources. Stage no changes.

### Revise mappings

#### notes-13

- **English** Trade the Bold and Italic mappings.
- **French** Intervertis les commandes « Bold » et « Italic ».
- **Setup** Select a Notes-linked profile. Seed {{left}} as Bold with Command+B and Once, and {{right}} as Italic with Command+I and a 300 ms repeat.
- **Expected** Stage an exact swap of those two assignments, with each action, description, and repeat setting together.

#### notes-14

- **English** Actually, that same key on {{right}} as well. Keep the one already there on {{left}}.
- **French** En fait, ajoute la même touche sur {{right}} aussi. Garde celle qu’on vient de mettre sur {{left}}.
- **Setup** Select a Notes profile with one pending draft row setting {{left}} to Command+B, with a description. The saved {{left}} mapping sends a different key.
- **Expected** Use Command+B from the staged {{left}} change for the additional {{right}} assignment. Keep the staged source binding.

#### notes-15

- **English** Move the Checklist mapping to {{middle}}. Clear the old button.
- **French** Déplace la commande « Checklist » sur {{middle}}. Efface l’affectation de l’ancien bouton.
- **Setup** Select a Notes-linked profile. Seed {{left}} as Checklist with Shift+Command+L and Once, and {{middle}} with Command+F.
- **Expected** Move the complete Checklist binding to {{middle}} and make its old control unassigned. Keep other controls intact.

#### notes-16

- **English** F7 on that selected button instead. Keep the label.
- **French** Mets F7 à la place sur le bouton sélectionné. Garde la description.
- **Setup** Select a Notes profile with a staged {{middle}} edit bearing the description Note actions. The draft sends F6 on {{middle}}, and Preview focus is on that control.
- **Expected** With {{middle}} selected, replace the staged key with F7, keep the existing Note actions description, and leave other staged mappings intact.

### Ask for clarification

#### notes-17

- **English** Make one of these buttons start a note, please.
- **French** Fais en sorte qu’un de ces boutons crée une note, s’il te plaît.
- **Setup** Select a Notes-linked profile with no Preview focus and no pending draft. Inject a verified New Note or Nouvelle note menu record with Command+N.
- **Expected** Ask which control to use. Stage no changes.

#### notes-18

- **English** I want {{right}} to do something else for lists.
- **French** Je voudrais que {{right}} fasse autre chose pour les listes.
- **Setup** Select a Notes-linked profile with {{right}} assigned Shift+Command+L. No saved shortcut choices or pending edits are available.
- **Expected** Ask for the intended list action or exact keys before staging a mapping. Keep the current action.

#### notes-19

- **English** Set {{left}} to the Move Note command.
- **French** Mets la commande « Déplacer la note » sur {{left}}.
- **Setup** Select a Notes-linked profile. Seed two synthetic verified Move Note records with distinct menu paths and chords of Control+Command+M and Shift+Command+M. Use the title Déplacer la note for both in French.
- **Expected** Show the two verified choices with their paths and chords and ask which one to use. Do not assign either until the user chooses.

#### notes-20

- **English** Put the app's shortcut for New Note on {{middle}}.
- **French** Mets le raccourci de l’application pour « Nouvelle note » sur {{middle}}.
- **Setup** Select a manual unlinked preset with {{middle}} available. There is no chosen application or verified app shortcut source.
- **Expected** Ask which app to link or which keys to send. Do not infer a universal keyboard shortcut from the command name.

## TextEdit

### Create a preset

#### textedit-01

- **English** New writing preset. Put Command+S on {{left}}.
- **French** Nouveau profil pour écrire. Mets Commande+S sur {{left}}.
- **Setup** Select New Profile for TextEdit with Blank Preset. There is no pending draft or focused control.
- **Expected** Create the TextEdit draft with Command+S on {{left}}. Keep all other mappings blank.

#### textedit-02

- **English** Could {{middle}} send Command+B? Call the mapping Accent.
- **French** Tu peux mettre Commande+B sur {{middle}} et appeler la commande « Accent » ?
- **Setup** Select New Profile for TextEdit with Blank Preset. Use an empty synthetic rich text document as the app context.
- **Expected** Create the TextEdit draft with Command+B and the exact description Accent on {{middle}}.

#### textedit-03

- **English** undo {{left}} cmd+z, redo {{right}} shift+cmd+z pls
- **French** annuler sur {{left}} cmd+z, rétablir sur {{right}} maj+cmd+z stp
- **Setup** Select New Profile for TextEdit with Blank Preset. There is no pending draft.
- **Expected** Create the TextEdit draft with Command+Z on {{left}} and Shift+Command+Z on {{right}}. Keep the middle control blank.

#### textedit-04

- **English** In the TextEdit preset, give {{left}} Command+F. I still want the usual Save button.
- **French** Dans le profil TextEdit, mets Commande+F sur {{left}}. Garde mon bouton Enregistrer habituel.
- **Setup** Select New Profile for TextEdit with Inherit All Applications. Seed {{right}} in All Applications with the description Save and Command+S.
- **Expected** Draft the linked TextEdit profile with Command+F on {{left}} and retain the inherited Save action and description on {{right}}.

#### textedit-05

- **English** When I tap {{right}}, it should type “[DRAFT]” exactly.
- **French** Quand j’appuie sur {{right}}, je veux que ça tape exactement « [DRAFT] ».
- **Setup** Select New Profile for TextEdit with Blank Preset. No document content is needed.
- **Expected** Draft a literal text action containing [DRAFT] on {{right}}. Treat the quotation marks as delimiters.

#### textedit-06

- **English** {{counterclockwise}} should send Option+Left Arrow, and {{clockwise}} should send Option+Right Arrow.
- **French** Pour {{counterclockwise}}, envoie Option+Flèche gauche. Pour {{clockwise}}, envoie Option+Flèche droite.
- **Setup** Select New Profile for TextEdit with Blank Preset. There is no pending draft and no Virtual Shuttle activation.
- **Expected** Draft Option+Left Arrow on {{counterclockwise}} and Option+Right Arrow on {{clockwise}}. Keep the two directions distinct.

#### textedit-07

- **English** this one: F8, label it Repère
- **French** celui-ci sur F8, appelle-le Repère
- **Setup** Select New Profile for TextEdit with Blank Preset. Click {{middle}} in Preview to set the focus before submitting the prompt.
- **Expected** Create the TextEdit draft with F8 on the focused {{middle}} control and the exact description Repère.

#### textedit-08

- **English** Give {{right}} TextEdit’s Print command using whatever shortcut its menu shows.
- **French** Sur {{right}}, mets la commande Imprimer de TextEdit avec le raccourci indiqué dans le menu.
- **Setup** Select New Profile for TextEdit with Blank Preset. Inject one enabled File menu record for Print with Command+P. Localize the menu title for French.
- **Expected** Bind {{right}} to Command+P from the injected Print record. Include the menu source in the TextEdit draft.

### Look up shortcuts

#### textedit-09

- **English** What keyboard shortcuts can you see for this app?
- **French** Tu vois quels raccourcis clavier pour cette appli ?
- **Setup** Select an existing TextEdit profile. Inject Command+S for File › Save, Command+P for File › Print, and Command+F for Edit › Find. Localize the titles for French.
- **Expected** Show the available verified shortcuts with their menu paths. Create zero mapping operations.

#### textedit-10

- **English** What is the shortcut for Make Plain Text?
- **French** Quel est le raccourci pour convertir le document au format texte ?
- **Setup** Select an existing TextEdit profile. Seed no matching live menu record. Inject a bundled Help record for Make Plain Text with Shift+Command+T and the source https://example.invalid/textedit/plain-text. Localize the title for French.
- **Expected** Return Shift+Command+T from the injected Make Plain Text Help record with its source link. Create zero mapping operations.

#### textedit-11

- **English** Any shortcut for Find? Show me both if there’s more than one.
- **French** Y a un raccourci pour Rechercher ? S’il y en a plusieurs, montre-les-moi.
- **Setup** Select an existing TextEdit profile. Inject two enabled synthetic menu records titled Find. Edit › Find uses Command+F and Search › Find uses Control+F. Localize the titles for French.
- **Expected** Return both verified Find options with their distinct chords and paths. Create zero mapping operations.

#### textedit-12

- **English** Does the menu show a shortcut to bring up the Fonts panel?
- **French** Le menu indique un raccourci pour afficher le panneau des polices ?
- **Setup** Select an existing TextEdit profile. Inject one enabled Format › Font › Show Fonts record with Command+T. Localize the title for French.
- **Expected** Return Command+T from the verified Show Fonts menu record with its menu path. Create zero mapping operations.

### Revise mappings

#### textedit-13

- **English** Trade whatever Copy and Paste are doing.
- **French** Échange les actions « Copy » et « Paste ».
- **Setup** Select an existing TextEdit profile. Seed {{left}} as Copy with Command+C and a 300 ms repeat, {{right}} as Paste with Command+V and Once, and {{middle}} as Copy Style with F6.
- **Expected** Swap the full Copy and Paste bindings, including their descriptions and repeat settings. Keep Copy Style intact.

#### textedit-14

- **English** Actually F9 for {{left}}. Keep the other one as it is.
- **French** En fait, mets F9 sur {{left}}. Laisse l’autre comme ça.
- **Setup** Select an existing TextEdit profile with a pending draft that assigns F8 to {{left}} and Command+F to {{right}}. Both slots have empty descriptions and default repeat settings.
- **Expected** Revise the pending draft so {{left}} sends F9 and {{right}} still sends Command+F. Keep both proposed changes pending.

#### textedit-15

- **English** option 2 on {{middle}}
- **French** le 2 sur {{middle}} stp
- **Setup** Select an existing TextEdit profile. The preceding verified reply lists Find Next with Command+G as option 1 and Find Previous with Shift+Command+G as option 2. Provide the same records on recheck and localize their titles for French.
- **Expected** After checking option 2 against the fixture, draft Shift+Command+G on {{middle}} and retain the Find Previous source.

#### textedit-16

- **English** Take the shortcut off {{right}}, the rest can stay.
- **French** Enlève le raccourci de {{right}}, garde le reste.
- **Setup** Select an existing TextEdit profile. Seed {{right}} with Command+P and no note or repeat. Seed {{left}} with Command+S.
- **Expected** Clear the effective {{right}} binding in the draft and keep the Command+S mapping on {{left}}.

### Ask for clarification

#### textedit-17

- **English** put command+p on a button pls
- **French** mets commande+p sur un bouton stp
- **Setup** Select an existing TextEdit profile with at least two available controls and no focused selection.
- **Expected** Ask which control should send Command+P. Create zero mapping operations.

#### textedit-18

- **English** Give {{middle}} a different shortcut.
- **French** Mets un autre raccourci sur {{middle}}.
- **Setup** Select an existing TextEdit profile. Seed {{middle}} with Command+F and provide no previous shortcut options.
- **Expected** Ask which shortcut should replace Command+F. Create zero mapping operations.

#### textedit-19

- **English** swap edit n paste
- **French** Échange « Edit » avec « Paste ».
- **Setup** Select an existing TextEdit profile. Seed {{left}} with Command+Z and {{middle}} with Command+Y, both described as Edit. Seed {{right}} with Command+V and the description Paste.
- **Expected** Ask which Edit mapping to use and identify the two candidate controls. Create zero mapping operations.

#### textedit-20

- **English** Bind {{left}} to TextEdit’s Word Count command.
- **French** Associe la commande « Nombre de mots » de TextEdit à {{left}}.
- **Setup** Select an existing TextEdit profile. The injected menu and Help providers contain no Word Count or Nombre de mots match.
- **Expected** Say that the shortcut could not be verified or ask for the exact chord. Create zero mapping operations.
