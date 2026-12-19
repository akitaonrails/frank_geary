/*
 * Copyright 2026 AkitaOnRails
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later). See the COPYING file in this distribution.
 */

public class Geary.Imap.ClientServiceTest : TestCase {


    public ClientServiceTest() {
        base("Geary.Imap.ClientServiceTest");
        add_test("disconnect_handler_lifecycle", disconnect_handler_lifecycle);
        add_test("pool_recovery_needed_sessions", pool_recovery_needed_sessions);
    }

    public void disconnect_handler_lifecycle() throws GLib.Error {
        var account = new Geary.AccountInformation(
            "test",
            Geary.ServiceProvider.OTHER,
            new Mock.CredentialsMediator(),
            new Geary.RFC822.MailboxAddress(null, "test@example.com")
        );
        var endpoint = new Geary.Endpoint(
            new GLib.NetworkAddress("localhost", 143),
            Geary.TlsNegotiationMethod.NONE,
            0
        );
        var service = new ClientService(
            account,
            account.incoming,
            endpoint
        );
        var session = new ClientSession(endpoint, new Quirks());

        service.track_session_disconnect(session);
        assert_true(service.is_tracking_session_disconnect(session));

        service.untrack_session_disconnect(session);
        assert_false(service.is_tracking_session_disconnect(session));
    }

    public void pool_recovery_needed_sessions() throws GLib.Error {
        // Healthy pool at min size needs no extra sessions unless claiming
        assert_equal<int?>(
            ClientService.get_needed_pool_sessions(
                2, 2, false, Geary.ClientService.Status.CONNECTED
            ),
            0
        );
        assert_equal<int?>(
            ClientService.get_needed_pool_sessions(
                2, 2, true, Geary.ClientService.Status.CONNECTED
            ),
            1
        );

        // Zero-sized pool at startup does not open background sessions
        assert_equal<int?>(
            ClientService.get_needed_pool_sessions(
                0, 0, false, Geary.ClientService.Status.UNKNOWN
            ),
            0
        );

        // If one session errored and flipped status to CONNECTION_FAILED while
        // other sessions remain (>= min_pool_size), check_pool must still open
        // a probe session so notify_connected() can restore CONNECTED status.
        assert_equal<int?>(
            ClientService.get_needed_pool_sessions(
                2, 2, false, Geary.ClientService.Status.CONNECTION_FAILED
            ),
            1
        );
    }

}
