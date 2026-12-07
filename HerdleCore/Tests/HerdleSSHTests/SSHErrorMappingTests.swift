import Foundation
import Testing
import NIOCore
import Citadel
@testable import HerdleSSH
@testable import HerdleCore

@Test func mapsTransportErrors() {
    #expect(SSHErrorMapping.map(IOError(errnoCode: ECONNREFUSED, reason: "connect")) == .remoteLoginOff)
    #expect(SSHErrorMapping.map(IOError(errnoCode: EHOSTUNREACH, reason: "connect")) == .unreachable)
    #expect(SSHErrorMapping.map(ChannelError.connectTimeout(.seconds(10))) == .unreachable)
    #expect(SSHErrorMapping.map(SSHClientError.allAuthenticationOptionsFailed) == .authRefused)
    #expect(SSHErrorMapping.map(HCError.exited(code: 127, stderr: "")) == .hcNotFound)
    #expect(SSHErrorMapping.map(ConnectionError.hostKeyChanged(expected: "a", received: "b")) == .hostKeyChanged(expected: "a", received: "b"))
}
