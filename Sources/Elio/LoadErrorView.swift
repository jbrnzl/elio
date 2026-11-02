import Foundation
import SwiftUI

struct LoadError: Equatable {
    enum Kind: Equatable {
        case unknownHost, cannotConnect, timedOut, offline, insecure, failed
    }

    let kind: Kind
    let url: URL

    var host: String { url.host() ?? url.absoluteString }

    // Cancelled loads, policy interruptions (downloads, ⌘-clicks) and other domains are not failures the user should see.
    static func kind(for error: NSError) -> Kind? {
        guard error.domain == NSURLErrorDomain else { return nil }
        switch error.code {
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return .unknownHost
        case NSURLErrorCannotConnectToHost:
            return .cannotConnect
        case NSURLErrorTimedOut:
            return .timedOut
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff:
            return .offline
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected,
             NSURLErrorClientCertificateRequired, NSURLErrorAppTransportSecurityRequiresSecureConnection:
            return .insecure
        case NSURLErrorBadServerResponse, NSURLErrorHTTPTooManyRedirects, NSURLErrorRedirectToNonExistentLocation,
             NSURLErrorZeroByteResource, NSURLErrorCannotDecodeRawData, NSURLErrorCannotDecodeContentData, NSURLErrorCannotParseResponse:
            return .failed
        default:
            return nil
        }
    }
}

struct LoadErrorView: View {
    let session: FilSession
    let error: LoadError

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 28, weight: .semibold))
                Text(detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(error.url.absoluteString)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 10) {
                    Button("Réessayer") { session.load(error.url) }
                        .keyboardShortcut(.defaultAction)
                    if error.kind == .unknownHost, let search = SearchEngine.current.url(for: searchQuery) {
                        Button("Chercher « \(searchQuery) » sur \(SearchEngine.current.name)") { session.load(search) }
                    }
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 120)
            .padding(.bottom, 100)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var searchQuery: String {
        error.host.hasPrefix("www.") ? String(error.host.dropFirst(4)) : error.host
    }

    private var symbol: String {
        switch error.kind {
        case .unknownHost: "questionmark.circle"
        case .cannotConnect, .failed: "exclamationmark.circle"
        case .timedOut: "clock"
        case .offline: "wifi.slash"
        case .insecure: "lock.slash"
        }
    }

    private var title: String {
        switch error.kind {
        case .unknownHost: "Ce site est introuvable"
        case .cannotConnect: "Ce site ne répond pas"
        case .timedOut: "Ce site met trop de temps à répondre"
        case .offline: "Pas de connexion internet"
        case .insecure: "Connexion non sécurisée"
        case .failed: "Ce site ne fonctionne pas"
        }
    }

    private var detail: String {
        switch error.kind {
        case .unknownHost: "Aucun site ne répond à l’adresse \(error.host). Elle est peut-être mal écrite, ou le site n’existe plus."
        case .cannotConnect: "\(error.host) existe, mais refuse la connexion pour le moment. Le site est sans doute en panne."
        case .timedOut: "\(error.host) n’a pas répondu à temps. Il est peut-être surchargé : réessaie dans un moment."
        case .offline: "Vérifie ton Wi-Fi ou ton câble, puis réessaie."
        case .insecure: "Elio n’a pas pu vérifier l’identité de \(error.host). Pour te protéger, la page ne s’ouvre pas."
        case .failed: "\(error.host) a renvoyé une réponse qu’Elio ne sait pas afficher."
        }
    }
}
