/*
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later). See the COPYING file in this distribution.
 */

class ConversationList.UnifiedInboxTest : TestCase {

    public UnifiedInboxTest() {
        base("ConversationList.UnifiedInboxTest");
        add_test("sidebar_order_and_selection", sidebar_order_and_selection);
        add_test("merges_and_removes_sources", merges_and_removes_sources);
        add_test("already_started_monitor_and_duplicate_guard", already_started_monitor_and_duplicate_guard);
        add_test("sidebar_unread_and_has_new_emphasis", sidebar_unread_and_has_new_emphasis);
        add_test("row_disconnects_signals_on_destroy", row_disconnects_signals_on_destroy);
    }

    public void sidebar_order_and_selection() throws GLib.Error {
        var first = new_inbox("first");
        var second = new_inbox("second");
        var sidebar = new FolderList.Tree();
        bool unified_selected = false;
        sidebar.unified_inbox_selected.connect(() => { unified_selected = true; });

        sidebar.add_folder(new Application.FolderContext(first));
        assert_false(sidebar.select_unified_inbox());
        sidebar.add_folder(new Application.FolderContext(second));
        assert_true(sidebar.select_unified_inbox());
        assert_true(unified_selected);

        Gtk.TreePath? path;
        sidebar.get_cursor(out path, null);
        assert_equal(path.to_string(), "0:0");
        assert_equal<int?>(sidebar.get_inbox_folders().size, 2);

        assert_true(sidebar.select_inbox(second.account));
        assert_true(sidebar.selected == second);
        sidebar.remove_account(second.account);
        assert_false(sidebar.select_unified_inbox());
        assert_equal<int?>(sidebar.get_inbox_folders().size, 1);
        sidebar.remove_account(first.account);
        sidebar.destroy();
    }

    public void merges_and_removes_sources() throws GLib.Error {
        var older = new_inbox("older");
        var newer = new_inbox("newer");
        var first = new Geary.App.ConversationMonitor(older, NONE, 10);
        var second = new Geary.App.ConversationMonitor(newer, NONE, 10);
        var model = new Model();
        model.add_monitor(first);
        model.add_monitor(second);

        // Both accounts use the same local message ID and folder path.
        load_message(first, older, new GLib.DateTime.from_unix_utc(100));
        assert_true(model.is_loading);
        load_message(second, newer, new GLib.DateTime.from_unix_utc(200));

        assert_false(model.is_loading);
        assert_equal<uint?>(model.get_n_items(), 2);
        assert_true(((Geary.App.Conversation) model.get_item(0)).base_folder == newer);
        assert_true(((Geary.App.Conversation) model.get_item(1)).base_folder == older);

        model.remove_monitor(second);
        assert_equal<uint?>(model.get_n_items(), 1);
        assert_true(((Geary.App.Conversation) model.get_item(0)).base_folder == older);
        model.remove_monitor(first);
        assert_equal<uint?>(model.get_n_items(), 0);

        stop_monitor(first, older);
        stop_monitor(second, newer);
    }

    public void already_started_monitor_and_duplicate_guard() throws GLib.Error {
        var inbox = new_inbox("started");
        var monitor = new Geary.App.ConversationMonitor(inbox, NONE, 10);
        load_message(monitor, inbox, new GLib.DateTime.from_unix_utc(150));

        var model = new Model();
        model.add_monitor(monitor);
        assert_false(model.is_loading);
        assert_equal<uint?>(model.get_n_items(), 1);

        // Duplicate conversations_added delivery must not duplicate rows
        monitor.conversations_added(monitor.read_only_view);
        assert_equal<uint?>(model.get_n_items(), 1);

        stop_monitor(monitor, inbox);
    }

    public void sidebar_unread_and_has_new_emphasis() throws GLib.Error {
        var first_props = new Mock.FolderPoperties(5, 3);
        var second_props = new Mock.FolderPoperties(4, 2);
        var first = new_inbox("first", first_props);
        var second = new_inbox("second", second_props);

        var branch = new FolderList.InboxesBranch();
        branch.add_inbox(new Application.FolderContext(first));
        branch.add_inbox(new Application.FolderContext(second));

        assert_equal<int?>(branch.unified.get_count(), 5);
        // Existing unread count alone must not bold the entry; only newly arrived mail does
        assert_false(branch.unified.is_emphasized());

        first_props.set_unread(1);
        assert_equal<int?>(branch.unified.get_count(), 3);

        var first_entry = branch.get_entry_for_account(first.account);
        assert_non_null(first_entry);
        first_entry.set_has_new(true);
        branch.update_has_new();
        assert_true(branch.unified.is_emphasized());

        first_entry.set_has_new(false);
        branch.update_has_new();
        assert_false(branch.unified.is_emphasized());
    }

    public void row_disconnects_signals_on_destroy() throws GLib.Error {
        var inbox = new_inbox("row-destroy");
        var monitor = new Geary.App.ConversationMonitor(inbox, NONE, 10);
        load_message(monitor, inbox, new GLib.DateTime.from_unix_utc(300));

        var convo = Geary.Collection.first(monitor.read_only_view);
        assert_non_null(convo);
        var config = new Application.Configuration(Application.Client.SCHEMA_ID);
        Row? kept = new Row(config, convo, false, true);
        kept.destroy();

        // Emitting signals while a GObject ref outlives Gtk.Widget.destroy()
        // must not touch disposed template children
        inbox.account.information.changed();
        var latest = convo.get_latest_recv_email(ANYWHERE);
        if (latest != null) {
            convo.email_flags_changed(latest);
        }
        kept = null;

        stop_monitor(monitor, inbox);
    }

    private Mock.Folder new_inbox(string id,
                                  Mock.FolderPoperties? properties = null) {
        var info = new Geary.AccountInformation(
            id, OTHER, new Mock.CredentialsMediator(),
            new Geary.RFC822.MailboxAddress(null, id + "@example.com")
        );
        var root = new Geary.FolderRoot("#test", false);
        return new Mock.Folder(new Mock.Account(info), properties,
                               root.get_child("INBOX"), INBOX, null);
    }

    private void load_message(Geary.App.ConversationMonitor monitor,
                              Mock.Folder folder,
                              GLib.DateTime received) throws GLib.Error {
        var email = new Geary.Email(new Mock.EmailIdentifer(1));
        email.set_send_date(new Geary.RFC822.Date(received));
        email.set_email_properties(new Mock.EmailProperties(received));
        email.set_originators(
            new Geary.RFC822.MailboxAddresses.single(
                new Geary.RFC822.MailboxAddress("Sender", "sender@example.com")
            ),
            null,
            null
        );
        email.set_full_references(
            new Geary.RFC822.MessageID("test@example.com"), null, null
        );

        var paths = new Gee.HashMultiMap<Geary.EmailIdentifier, Geary.FolderPath>();
        paths.set(email.id, folder.path);
        folder.expect_call("open_async");
        folder.expect_call("list_email_by_id_async")
            .returns_object(new Gee.ArrayList<Geary.Email>.wrap({email}));
        var account = (Mock.Account) folder.account;
        account.expect_call("get_special_folder");
        account.expect_call("get_special_folder");
        account.expect_call("get_special_folder");
        account.expect_call("local_search_message_id_async");
        account.expect_call("get_containing_folders_async").returns_object(paths);

        monitor.start_monitoring.begin(NONE, null, this.async_completion);
        monitor.start_monitoring.end(async_result());
        wait_for_signal(monitor, "scan-completed");
        account.assert_expectations();
        folder.assert_expectations();
    }

    private void stop_monitor(Geary.App.ConversationMonitor monitor,
                               Mock.Folder folder) throws GLib.Error {
        folder.expect_call("close_async");
        monitor.stop_monitoring.begin(null, this.async_completion);
        monitor.stop_monitoring.end(async_result());
        folder.assert_expectations();
    }
}
