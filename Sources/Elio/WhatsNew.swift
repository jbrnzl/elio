import SwiftUI

struct ReleaseNotes: Identifiable {
    let version: String
    let items: [String]

    var id: String { version }
}

// What changed, newest first. Add the next version's entry before running release.sh.
enum WhatsNew {
    static let releases = [
        ReleaseNotes(version: "0.49", items: [
            "La visite guidée apprend ⌘L et ⌘Y : l’Historique s’ouvre avec ⌘Y, le résumé de la page apparaît quand on efface l’adresse affichée par ⌘L, et taper « aide » dans ⌘L relance la visite.",
        ]),
        ReleaseNotes(version: "0.48", items: [
            "Les fils s’appellent désormais des onglets, partout dans Elio. ⌘T ouvre un nouvel onglet sans demander de quoi il parle.",
            "La grille des onglets (⇧⌘F) disparaît : la barre latérale et l’Historique suffisent. Dans ⌘K, un onglet affiche son site, et les pages déjà visitées se retrouvent par l’Historique.",
            "La visite guidée est réécrite autour des onglets, avec des étapes qui font ce qu’elles annoncent.",
        ]),
        ReleaseNotes(version: "0.47", items: [
            "YouTube ne bloque plus les vidéos avec l’écran sur les bloqueurs de publicité : elles démarrent directement, avec le son.",
            "Le premier Short YouTube se lit comme les suivants.",
        ]),
        ReleaseNotes(version: "0.46", items: [
            "Sur TF1+ et 6play, les pubs vidéo sont remplacées par un silence : le lecteur ne bloque plus et ne réclame plus de désactiver le bloqueur.",
            "Quand TF1+ demande si tu es toujours là, Elio répond « Reprendre » pour toi.",
            "La vidéo flottante reste à l’écran quand le lecteur se met en pause ou passe à l’épisode suivant.",
        ]),
        ReleaseNotes(version: "0.45", items: [
            "Chaque espace a ses favoris. Clic droit sur un favori : « Dans tous les espaces » le garde partout, comme tes favoris d’avant.",
            "Un favori glissé sur un autre espace y reste favori.",
            "La liste de la barre latérale ne se bloque plus quand on la fait défiler un peu en biais.",
            "La fenêtre de la vidéo flottante s’agrandit par un coin sans revenir à sa taille.",
        ]),
        ReleaseNotes(version: "0.44", items: [
            "En changeant d’espace, la liste de la barre latérale ne déborde plus sur la page.",
        ]),
        ReleaseNotes(version: "0.43", items: [
            "Lâche un fil au milieu d’un autre dans la barre latérale : les deux s’ouvrent côte à côte. Le haut et le bas d’une ligne servent toujours à la ranger.",
        ]),
        ReleaseNotes(version: "0.42", items: [
            "Elio ne se ferme plus tout seul après le chargement d’une page.",
        ]),
        ReleaseNotes(version: "0.41", items: [
            "La frise devient l’Historique : il se cherche, se range par jour et s’ouvre depuis la couche.",
            "Dans ⌘T, le nom d’une épingle correspond à son adresse et à son icône ; les favoris portent un badge.",
            "Un cadenas dans la barre d’adresse montre si la connexion est sûre, et permet d’effacer les données, le cache et les cookies du site.",
            "⌘F ouvre toujours la recherche dans la page, aussi dans un aperçu.",
            "Un fil fermé quitte la barre latérale en douceur.",
            "Avec un média en lecture, la liste de la barre latérale s’arrête au-dessus de la barre média.",
            "Les favoris se réordonnent dans leur grille sans tomber parmi les épingles.",
            "Avec deux écrans, la barre latérale se replie quand le pointeur part sur l’autre écran.",
            "Traduire la page : une langue ne se télécharge qu’une fois, et la page se traduit dès qu’elle est installée.",
            "Un lien ou un bouton qui ne fait que télécharger un fichier le télécharge, au lieu de laisser une page blanche ou de ne rien faire.",
        ]),
        ReleaseNotes(version: "0.40", items: [
            "Clic droit › Dupliquer copie un fil ou une épingle avec son adresse et son historique ; aussi dans Espaces et dans la couche.",
            "Au clic droit sur un lien, « Ouvrir le lien dans un nouveau fil » vient en premier, puis la vue partagée.",
            "Le clic droit propose aussi d’ouvrir les images cliquables et les liens que la page cache sous un calque.",
            "Revenir en arrière vers un autre site dans un fil réveillé retrouve l’endroit où tu étais dans la page.",
            "Redimensionner l’image dans l’image n’est plus gêné par Elio.",
        ]),
        ReleaseNotes(version: "0.39", items: [
            "Le bouton « retour à la page » de l’image dans l’image marche au premier clic, et la vidéo revient bien dans la page.",
        ]),
        ReleaseNotes(version: "0.38", items: [
            "Balaie deux doigts sur l’image dans l’image : elle suit tes doigts puis s’aimante dans un coin, au même endroit qu’à la souris.",
            "La demande d’accès Accessibilité s’affiche par-dessus tout, même quand Elio est caché.",
        ]),
        ReleaseNotes(version: "0.37", items: [
            "Glisse deux doigts sur l’image dans l’image pour la déplacer (Elio demande l’accès Accessibilité au premier geste).",
            "Quand le site met la vidéo en pause ou passe à l’épisode suivant, elle revient flotter toute seule.",
        ]),
        ReleaseNotes(version: "0.36", items: [
            "L’image dans l’image revient après qu’une page a planté : il suffit de la recharger.",
        ]),
        ReleaseNotes(version: "0.35", items: [
            "Un lien qu’un site ouvre dans une nouvelle fenêtre quand tu cliques s’ouvre directement, sans « Onglet bloqué ».",
            "Traduire la page : la langue est reconnue d’après le texte, et tu peux la choisir quand Elio croit la page déjà en français.",
            "Le bouton de fermeture de l’image dans l’image répond au premier clic.",
            "Passer en image dans l’image ne met plus la vidéo en pause.",
            "Cliquer sur un autre écran ne lance plus l’image dans l’image tant que la page de la vidéo reste visible.",
            "Les favoris se déplacent de nouveau dans la barre latérale, même après un renommage resté ouvert.",
        ]),
        ReleaseNotes(version: "0.34", items: [
            "YouTube : une vidéo qui se bloque est notée dans le journal d’Elio, pour trouver d’où vient « La lecture de votre vidéo se bloque ? ».",
        ]),
        ReleaseNotes(version: "0.33", items: [
            "Pincer à deux doigts zoome dans la page ; la vue des fils s’ouvre avec ⇧⌘F.",
            "« gpt » puis Tab pose ta question à ChatGPT depuis la barre.",
        ]),
        ReleaseNotes(version: "0.32", items: [
            "Une vidéo en plein écran n’a plus de bande en haut.",
        ]),
        ReleaseNotes(version: "0.31", items: [
            "YouTube : l’écran « Les bloqueurs de publicité ne respectent pas les conditions d’utilisation » est reconnu ; Elio redemande la vidéo et elle repart.",
            "⌃Tab passe par les pages ouvertes de tous les espaces.",
            "Traduire la page : la langue du site est reconnue, les langues ne se téléchargent qu’une fois, et un échec s’explique en un message.",
            "L’image dans l’image ne disparaît plus pendant une coupure pub, et la vidéo ne joue plus en double à ton retour.",
            "Glisser un fil vers les épingles ou un autre espace marche à chaque fois.",
            "Un clic du milieu sur une épingle fermée la retire de la barre latérale.",
            "Un dossier fermé montre ses épingles ouvertes.",
            "Dans un aperçu, précédent et suivant agissent sur l’aperçu.",
            "En Split View, la barre du haut couvre les deux pages.",
            "L’icône ne change plus au lancement : elle suit le thème clair ou sombre dès le Dock.",
        ]),
        ReleaseNotes(version: "0.30", items: [
            "La barre du haut se replie en douceur : ses boutons ne clignotent plus, et elle attend que la page ait vraiment défilé.",
            "Clic droit › Traduire la page : le texte est traduit sur place par macOS, sans quitter le site ni perdre ta connexion.",
            "Les fenêtres qu’un site ouvre tout seul à chaque clic ne s’affichent plus en aperçu : un message propose de les ouvrir.",
            "La page vide ne fait plus travailler le processeur quand Elio est en arrière-plan.",
            "Le bouton Imprimer d’une page ouvre la boîte d’impression, et ⌘P imprime la page.",
            "Désépingler une épingle qui n’est pas ouverte la retire simplement de la barre latérale.",
            "Un fil qui se réveille n’affiche plus une image floue et déformée de sa page.",
            "YouTube : ce qu’Elio change dans la page ne se distingue plus de l’original, pour ne plus déclencher l’écran anti-bloqueur.",
        ]),
        ReleaseNotes(version: "0.29", items: [
            "Un bouclier dans la barre d’adresse coupe ou remet le blocage des pubs pour le site, en un clic ; il reste affiché tant que les pubs y sont autorisées.",
        ]),
        ReleaseNotes(version: "0.28", items: [
            "Un dossier fermé laisse voir l’épingle affichée : elle ne disparaît plus quand tu l’ouvres depuis ⌘T ou un autre espace.",
            "⌃Tab passe aussi par les pages ouvertes rangées dans un dossier fermé.",
            "Les extensions sont dans le menu en bas à gauche.",
            "Un clic droit sur un fil le met dans un dossier, ou en crée un ; un dossier se supprime depuis son menu, ses épingles restent.",
            "L’image dans l’image démarre aussi quand tu passes à une autre app ; la vidéo revient dans la page à ton retour.",
            "L’image dans l’image prend aussi les vidéos des sites qui la désactivent.",
        ]),
        ReleaseNotes(version: "0.27", items: [
            "YouTube : quand le site bloque la lecture à cause du blocage des pubs, Elio redemande la vidéo et elle repart, sans pub.",
        ]),
        ReleaseNotes(version: "0.26", items: [
            "Nouvelle fenêtre : la page est une carte à côté d’une barre latérale en verre sombre.",
            "La barre d’adresse se place toute seule : dans la barre latérale quand elle est accrochée, au-dessus de la page sinon.",
            "Un menu en bas à gauche pour les fenêtres, les espaces, la frise du temps et les réglages.",
            "Les téléchargements sont en bas à droite de la barre latérale.",
            "Un fil rouvert retombe sur son adresse exacte, même sur les sites qui changent de page sans recharger.",
            "Plus de bip quand une page n’utilise pas les flèches du clavier.",
        ]),
        ReleaseNotes(version: "0.25", items: [
            "Les liens faits pour une app du Mac (Zoom, Spotify…) lui sont passés, après t’avoir demandé.",
            "Une page t’explique quand le bloqueur de contenu arrête un chargement.",
            "La couche ne met une action en premier que si tu tapes sa commande.",
            "La liste de la barre latérale fait de la place à la barre média sans sauter.",
        ]),
        ReleaseNotes(version: "0.24", items: [
            "Une barre média en bas de la barre latérale : pause, piste précédente et suivante.",
            "L’image dans l’image démarre toute seule pour une vidéo qui joue avec du son.",
            "Les PDF s’ouvrent dans le fil au lieu d’être téléchargés.",
            "⌘Z et ⇧⌘Z annulent et rétablissent les actions de la barre latérale.",
        ]),
        ReleaseNotes(version: "0.23", items: [
            "Les fils ouverts restent chargés et reviennent avec leur historique.",
            "Une épingle fermée revient à sa page et à son titre.",
            "Un lien venu d’une autre app n’ouvre plus de fenêtre vide.",
        ]),
    ]

    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    // Notes written ahead of a release that this copy does not run yet.
    static func isUpcoming(_ version: String, current: String) -> Bool {
        !current.isEmpty && version.compare(current, options: .numeric) == .orderedDescending
    }
}

struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Nouveautés")
                .font(.system(size: 17, weight: .semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(WhatsNew.releases) { release in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 8) {
                                Text("Elio \(release.version)")
                                    .font(.system(size: 13, weight: .semibold))
                                if WhatsNew.isUpcoming(release.version, current: WhatsNew.current) {
                                    Text("Bientôt")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(.primary.opacity(0.07), in: .capsule)
                                }
                            }
                            ForEach(release.items, id: \.self) { item in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("•").foregroundStyle(.tertiary)
                                    Text(item).fixedSize(horizontal: false, vertical: true)
                                }
                                .font(.system(size: 13))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            HStack {
                Spacer()
                Button("OK") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440, height: 460)
    }
}
