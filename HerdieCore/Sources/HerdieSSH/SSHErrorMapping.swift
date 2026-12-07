import Citadel
import Foundation
import HerdieCore
import NIOCore
import NIOPosix

public enum SSHErrorMapping {
    public static func map(_ error: Error) -> ConnectionError {
        if let e = error as? ConnectionError { return e }
        if case SSHClientError.allAuthenticationOptionsFailed = error { return .authRefused }
        if let io = error as? IOError { return map(errno: io.errnoCode) ?? .other(io.description) }
        if let e = error as? NIOConnectionError {
            if let first = e.connectionErrors.first?.error { return map(first) }
            return .unreachable   // DNS failure: name does not resolve (Tailscale off)
        }
        if let e = error as? ChannelError, case .connectTimeout = e { return .unreachable }
        return ConnectionError.from(error)
    }

    static func map(errno: Int32) -> ConnectionError? {
        switch errno {
        case ECONNREFUSED: .remoteLoginOff
        case EPERM, EACCES: .localNetworkBlocked
        case EHOSTUNREACH, ENETUNREACH, ETIMEDOUT, EHOSTDOWN, ENETDOWN: .unreachable
        default: nil
        }
    }
}
