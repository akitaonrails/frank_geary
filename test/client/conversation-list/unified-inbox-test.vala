/*
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later). See the COPYING file in this distribution.
 */

class ConversationList.UnifiedInboxTest : TestCase {

    public UnifiedInboxTest() {
        base("ConversationList.UnifiedInboxTest");
        add_test("sidebar_order_and_selection", sidebar_order_and_selection);
        add_test("merges_and_removes_sources", merges_and_removes_sources);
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

    private Mock.Folder new_inbox(string id) {
        var info = new Geary.AccountInformation(
            id, OTHER, new Mock.CredentialsMediator(),
            new Geary.RFC822.MailboxAddress(null, id + "@example.com")
        );
        var root = new Geary.FolderRoot("#test", false);
        return new Mock.Folder(new Mock.Account(info), null,
                               root.get_child("INBOX"), INBOX, null);
    }

    private void load_message(Geary.App.ConversationMonitor monitor,
                              Mock.Folder folder,
                              GLib.DateTime received) throws GLib.Error {
        var email = new Geary.Email(new Mock.EmailIdentifer(1));
        email.set_send_date(new Geary.RFC822.Date(received));
        email.set_email_properties(new Mock.EmailProperties(received));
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
