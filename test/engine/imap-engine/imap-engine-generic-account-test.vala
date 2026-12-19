/*
 * Copyright 2019 Michael Gratton <mike@vee.net>
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later). See the COPYING file in this distribution.
 */

public class Geary.ImapEngine.GenericAccountTest : TestCase {


    private class MiniImapServer : GLib.Object {

        private GLib.ThreadedSocketService service =
            new GLib.ThreadedSocketService(4);
        private GLib.Cancellable running = new GLib.Cancellable();
        private GLib.Mutex connections_mutex = GLib.Mutex();
        private Gee.List<GLib.SocketConnection> active_connections =
            new Gee.ArrayList<GLib.SocketConnection>();
        public uint16 port { get; private set; }

        public MiniImapServer() throws GLib.Error {
            this.port = this.service.add_any_inet_port(null);
            this.service.run.connect((conn) => {
                handle_connection(conn);
                return true;
            });
            this.service.start();
        }

        public GLib.SocketConnectable get_client_address() {
            return new GLib.NetworkAddress("127.0.0.1", this.port);
        }

        public void send_unilateral_bye_and_close_all() {
            GLib.SocketConnection[] snapshot;
            this.connections_mutex.lock();
            snapshot = this.active_connections.to_array();
            this.connections_mutex.unlock();

            foreach (var conn in snapshot) {
                try {
                    if (conn.is_connected()) {
                        var out_stream = new GLib.DataOutputStream(
                            conn.output_stream
                        );
                        out_stream.put_string("* BYE Autologout\r\n");
                        out_stream.flush();
                        conn.close(null);
                    }
                } catch (GLib.Error err) {
                    // Expected if already closed
                }
            }
        }

        public void stop() {
            this.service.stop();
            this.running.cancel();
            this.connections_mutex.lock();
            var snapshot = this.active_connections.to_array();
            this.active_connections.clear();
            this.connections_mutex.unlock();
            foreach (var conn in snapshot) {
                try {
                    conn.close(null);
                } catch (GLib.Error err) {
                }
            }
        }

        private void handle_connection(GLib.SocketConnection connection) {
            this.connections_mutex.lock();
            this.active_connections.add(connection);
            this.connections_mutex.unlock();

            try {
                var input = new GLib.DataInputStream(connection.input_stream);
                input.set_newline_type(CR_LF);
                var output = new GLib.DataOutputStream(connection.output_stream);
                output.put_string("* OK [CAPABILITY IMAP4rev1] test ready\r\n");
                output.flush();

                while (!this.running.is_cancelled()) {
                    size_t len;
                    string? line = input.read_line(out len, this.running);
                    if (line == null) {
                        break;
                    }
                    string[] parts = line.split(" ", 3);
                    if (parts.length < 2) {
                        continue;
                    }
                    string tag = parts[0];
                    string cmd = parts[1].down();

                    if (cmd == "login") {
                        output.put_string(
                            "%s OK [CAPABILITY IMAP4rev1] logged in\r\n".printf(tag)
                        );
                    } else if (cmd == "list") {
                        output.put_string(
                            "* LIST (\\HasNoChildren) \"/\" INBOX\r\n"
                        );
                        output.put_string("%s OK list done\r\n".printf(tag));
                    } else if (cmd == "select" || cmd == "examine") {
                        output.put_string("* 1 EXISTS\r\n");
                        output.put_string("* 0 RECENT\r\n");
                        output.put_string("* OK [UIDVALIDITY 1] ok\r\n");
                        output.put_string("* OK [UIDNEXT 2] ok\r\n");
                        output.put_string(
                            "%s OK [READ-WRITE] selected\r\n".printf(tag)
                        );
                    } else if (cmd == "fetch") {
                        output.put_string("* 1 FETCH (UID 1)\r\n");
                        output.put_string("%s OK fetch done\r\n".printf(tag));
                    } else if (cmd == "uid") {
                        string hdr =
                            "Date: Sat, 19 Dec 2026 10:00:00 +0000\r\n" +
                            "Message-ID: <msg1@example.com>\r\n\r\n";
                        output.put_string(
                            "* 1 FETCH (UID 1 FLAGS () INTERNALDATE \"19-Dec-2026 10:00:00 +0000\" RFC822.SIZE 128 BODY[HEADER.FIELDS (DATE IN-REPLY-TO MESSAGE-ID REFERENCES)] {%d}\r\n%s)\r\n".printf(
                                hdr.length, hdr
                            )
                        );
                        output.put_string("%s OK uid fetch done\r\n".printf(tag));
                    } else if (cmd == "logout") {
                        output.put_string("* BYE logging out\r\n");
                        output.put_string("%s OK logout\r\n".printf(tag));
                        output.flush();
                        break;
                    } else {
                        output.put_string("%s OK done\r\n".printf(tag));
                    }
                    output.flush();
                }
            } catch (GLib.Error err) {
                // Connection closed
            } finally {
                this.connections_mutex.lock();
                this.active_connections.remove(connection);
                this.connections_mutex.unlock();
                try {
                    if (connection.is_connected()) {
                        connection.close(null);
                    }
                } catch (GLib.Error err) {
                }
            }
        }

    }


    internal class TestAccount : GenericAccount {

        public bool drop_first_claimed_folder_session = false;
        public int folder_session_claims = 0;
        private Endpoint test_imap_endpoint;

        public TestAccount(AccountInformation config,
                           ImapDB.Account local,
                           Endpoint incoming_remote,
                           Endpoint outgoing_remote) {
            base(config, local, incoming_remote, outgoing_remote);
            this.test_imap_endpoint = incoming_remote;
        }

        protected override MinimalFolder new_folder(ImapDB.Folder local_folder) {
            return new MinimalFolder(
                this,
                local_folder,
                NONE
            );
        }

        public MinimalFolder create_test_inbox(ImapDB.Folder local_folder) {
            return new MinimalFolder(this, local_folder, INBOX);
        }

        public override async Imap.FolderSession
            claim_folder_session(Geary.FolderPath path,
                                 GLib.Cancellable? cancellable)
            throws GLib.Error {
            this.folder_session_claims++;
            var client = new Imap.ClientSession(
                this.test_imap_endpoint, new Imap.Quirks()
            );
            yield client.connect_async(2, cancellable);
            yield client.initiate_session_async(
                new Credentials(PASSWORD, "test", "password"),
                cancellable
            );

            var status = new Imap.StatusData(
                new Imap.MailboxSpecifier("INBOX"),
                1,
                0,
                new Imap.UID(2),
                new Imap.UIDValidity(1),
                1
            );
            var props = new Imap.FolderProperties.selectable(
                new Imap.MailboxAttributes(new Gee.ArrayList<Imap.MailboxAttribute>()),
                status,
                client.capabilities
            );
            var imap_folder = new Imap.Folder(path, props);
            var folder_session = yield new Imap.FolderSession(
                client, imap_folder, cancellable
            );

            if (this.drop_first_claimed_folder_session &&
                this.folder_session_claims == 1) {
                // Simulates the session dropping right after SELECT while
                // MinimalFolder.open_remote_session_locked yields on local DB
                // normalization before hooking session.disconnected.
                yield client.disconnect_async(null);
            }

            return folder_session;
        }

        public override async void release_folder_session(Imap.FolderSession session) {
            Imap.ClientSession? old_session = session.close();
            if (old_session != null) {
                try {
                    yield old_session.disconnect_async(null);
                } catch (GLib.Error err) {
                }
            }
        }

    }


    private GLib.File? tmp_dir = null;
    private Geary.AccountInformation? config = null;
    private ImapDB.Account? local_account = null;


    public GenericAccountTest() {
        base("Geary.ImapEngine.GenericAccountTest");
        add_test("to_email_identifier", to_email_identifier);
        add_test(
            "folder_recovers_when_session_disconnects_during_open",
            folder_recovers_when_session_disconnects_during_open
        );
        add_test(
            "folder_reopens_after_unilateral_server_bye",
            folder_reopens_after_unilateral_server_bye
        );
    }

    public override void set_up() throws GLib.Error {
        this.tmp_dir = GLib.File.new_for_path(
            GLib.DirUtils.make_tmp(
                "geary-imap-engine-generic-account-test-XXXXXX"
            )
        );

        this.config = new Geary.AccountInformation(
            "test",
            ServiceProvider.OTHER,
            new Mock.CredentialsMediator(),
            new Geary.RFC822.MailboxAddress(null, "test@example.com")
        );

        this.local_account = new ImapDB.Account(
            config,
            this.tmp_dir,
            GLib.File.new_for_path(Config.SOURCE_ROOT_DIR).get_child("sql")
        );
        this.local_account.open_async.begin(null, this.async_completion);
        this.local_account.open_async.end(async_result());
    }

    public override void tear_down() throws GLib.Error {
        this.local_account.close_async.begin(null, this.async_completion);
        this.local_account.close_async.end(async_result());
        this.local_account = null;
        this.config = null;

        delete_file(this.tmp_dir);
        this.tmp_dir = null;
    }

    public void to_email_identifier() throws GLib.Error {
        TestAccount test_article = new TestAccount(
            this.config,
            this.local_account,
            new Endpoint(new GLib.NetworkAddress("localhost", 143), NONE, 0),
            new Endpoint(new GLib.NetworkAddress("localhost", 25), NONE, 0)
        );

        assert_non_null(
            test_article.to_email_identifier(
                new GLib.Variant(
                    "(yr)", 'i', new GLib.Variant("(xx)", 1, 2)
                )
            )
        );
        assert_non_null(
            test_article.to_email_identifier(
                new GLib.Variant(
                    "(yr)", 'o', new GLib.Variant("(xx)", 1, 2)
                )
            )
        );
    }

    public void folder_recovers_when_session_disconnects_during_open()
        throws GLib.Error {
        var server = new MiniImapServer();
        TestAccount? test_article = null;
        MinimalFolder? inbox = null;
        try {
            test_article = set_up_connected_account(server);
            test_article.drop_first_claimed_folder_session = true;

            ImapDB.Folder local_inbox = create_empty_local_inbox_with_remote_count(1);
            inbox = test_article.create_test_inbox(local_inbox);

            inbox.open_async.begin(
                Folder.OpenFlags.NO_DELAY, new GLib.Cancellable(), this.async_completion
            );
            inbox.open_async.end(async_result());

            var timer = new GLib.Timer();
            timer.start();
            while (inbox.get_open_state() != Folder.OpenState.REMOTE &&
                   timer.elapsed() < 0.5) {
                this.main_loop.iteration(false);
            }

            // Must have discarded the dead first FolderSession and reopened a live one
            assert_equal<int?>(test_article.folder_session_claims, 2, "Expected retry claim");
            assert_true(inbox.get_open_state() == Folder.OpenState.REMOTE, "Expected valid REMOTE open state");

            Gee.List<Geary.Email>? listed = null;
            inbox.list_email_by_id_async.begin(
                null,
                20,
                Geary.Email.Field.REFERENCES | Geary.Email.Field.FLAGS | Geary.Email.Field.DATE,
                Folder.ListFlags.FORCE_UPDATE,
                null,
                this.async_completion
            );
            listed = inbox.list_email_by_id_async.end(async_result());

            assert_non_null(listed, "Expected remote emails to load instead of empty folder");
            assert_equal<int?>(listed.size, 1, "Expected 1 remote email loaded");
        } finally {
            tear_down_inbox_and_account(inbox, test_article, server);
        }
    }

    public void folder_reopens_after_unilateral_server_bye()
        throws GLib.Error {
        var server = new MiniImapServer();
        TestAccount? test_article = null;
        MinimalFolder? inbox = null;
        try {
            test_article = set_up_connected_account(server);

            ImapDB.Folder local_inbox = create_empty_local_inbox_with_remote_count(1);
            inbox = test_article.create_test_inbox(local_inbox);

            inbox.open_async.begin(
                Folder.OpenFlags.NO_DELAY, new GLib.Cancellable(), this.async_completion
            );
            inbox.open_async.end(async_result());

            var timer = new GLib.Timer();
            timer.start();
            while (inbox.get_open_state() != Folder.OpenState.REMOTE &&
                   timer.elapsed() < 2.0) {
                this.main_loop.iteration(false);
            }
            assert_true(inbox.get_open_state() == Folder.OpenState.REMOTE);
            assert_equal<int?>(test_article.folder_session_claims, 1);

            // Server unilaterally sends * BYE (REMOTE_CLOSE, non-error) while INBOX is held open
            server.send_unilateral_bye_and_close_all();

            timer.start();
            while ((test_article.folder_session_claims < 2 ||
                    inbox.get_open_state() != Folder.OpenState.REMOTE) &&
                   timer.elapsed() < 0.5) {
                this.main_loop.iteration(false);
            }

            assert_equal<int?>(
                test_article.folder_session_claims,
                2,
                "Expected folder to reopen remote session after unilateral BYE"
            );
            assert_true(
                inbox.get_open_state() == Folder.OpenState.REMOTE,
                "Expected folder to return to REMOTE state"
            );
        } finally {
            tear_down_inbox_and_account(inbox, test_article, server);
        }
    }

    private void tear_down_inbox_and_account(MinimalFolder? inbox,
                                             TestAccount? test_article,
                                             MiniImapServer server) {
        if (inbox != null && inbox.get_open_state() != Folder.OpenState.CLOSED) {
            try {
                inbox.close_async.begin(null, this.async_completion);
                inbox.close_async.end(async_result());
                inbox.wait_for_close_async.begin(null, this.async_completion);
                inbox.wait_for_close_async.end(async_result());
            } catch (GLib.Error err) {
            }
        }
        while (this.main_loop.pending()) {
            this.main_loop.iteration(false);
        }
        if (test_article != null) {
            try {
                test_article.imap.stop.begin(null, this.async_completion);
                test_article.imap.stop.end(async_result());
            } catch (GLib.Error err) {
            }
        }
        server.stop();
    }

    private TestAccount set_up_connected_account(MiniImapServer server)
        throws GLib.Error {
        this.config.incoming.credentials = new Credentials(
            PASSWORD, "test", "password"
        );
        var imap_endpoint = new Endpoint(
            server.get_client_address(), NONE, 2
        );
        var smtp_endpoint = new Endpoint(
            new GLib.NetworkAddress("127.0.0.1", 25), NONE, 2
        );
        var test_article = new TestAccount(
            this.config,
            this.local_account,
            imap_endpoint,
            smtp_endpoint
        );
        test_article.imap.min_pool_size = 0;
        test_article.imap.start.begin(null, this.async_completion);
        test_article.imap.start.end(async_result());

        // Claim and disconnect one warmup session so ClientService transitions to CONNECTED
        test_article.imap.claim_authorized_session_async.begin(
            null, this.async_completion
        );
        Imap.ClientSession warmup =
            test_article.imap.claim_authorized_session_async.end(async_result());
        warmup.disconnect_async.begin(null, this.async_completion);
        warmup.disconnect_async.end(async_result());
        assert_true(test_article.imap.current_status == ClientService.Status.CONNECTED);

        return test_article;
    }

    private ImapDB.Folder create_empty_local_inbox_with_remote_count(int total)
        throws GLib.Error {
        FolderPath path = this.local_account.imap_folder_root.get_child("INBOX");
        var status = new Imap.StatusData(
            new Imap.MailboxSpecifier("INBOX"),
            total,
            0,
            new Imap.UID(total + 1),
            new Imap.UIDValidity(1),
            total
        );
        var props = new Imap.FolderProperties.selectable(
            new Imap.MailboxAttributes(new Gee.ArrayList<Imap.MailboxAttribute>()),
            status,
            new Imap.Capabilities.empty(1)
        );
        var imap_folder = new Imap.Folder(path, props);
        this.local_account.clone_folder_async.begin(
            imap_folder, null, this.async_completion
        );
        return this.local_account.clone_folder_async.end(async_result());
    }

}
