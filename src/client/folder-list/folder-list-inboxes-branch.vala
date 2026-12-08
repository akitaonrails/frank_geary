/* Copyright 2016 Software Freedom Conservancy Inc.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

// A special branch that sits before the accounts branches, containing only
// the inboxes for all accounts.
public class FolderList.InboxesBranch : Sidebar.Branch {
    internal class UnifiedInboxEntry : Geary.BaseObject, Sidebar.Entry,
                                        Sidebar.SelectableEntry,
                                        Sidebar.EmphasizableEntry {
        private int unread = 0;
        private bool has_new = false;

        public string get_sidebar_name() { return _("Unified Inbox"); }
        public string? get_sidebar_tooltip() { return null; }
        public string? get_sidebar_icon() { return "mail-inbox-symbolic"; }
        public int get_count() { return this.unread; }
        public string to_string() { return get_sidebar_name(); }
        public bool is_emphasized() { return this.has_new; }

        internal void set_count(int unread) {
            if (this.unread != unread) {
                this.unread = unread;
                entry_changed();
            }
        }

        internal void set_has_new(bool has_new) {
            if (this.has_new != has_new) {
                this.has_new = has_new;
                entry_changed();
            }
        }
    }

    internal UnifiedInboxEntry unified { get; private set; }

    public Gee.HashMap<Geary.Account, InboxFolderEntry> folder_entries {
        get; private set; default = new Gee.HashMap<Geary.Account, InboxFolderEntry>(); }

    public InboxesBranch() {
        base(
            new Sidebar.Header(_("Inboxes")),
            STARTUP_OPEN_GROUPING,
            inbox_comparator
        );
        this.unified = new UnifiedInboxEntry();
        graft(get_root(), this.unified);
    }

    private static int inbox_comparator(Sidebar.Entry a, Sidebar.Entry b) {
        if (a == b) {
            return 0;
        }
        if (a is UnifiedInboxEntry) {
            return -1;
        }
        if (b is UnifiedInboxEntry) {
            return 1;
        }
        assert(a is InboxFolderEntry);
        assert(b is InboxFolderEntry);

        InboxFolderEntry entry_a = (InboxFolderEntry) a;
        InboxFolderEntry entry_b = (InboxFolderEntry) b;
        return Geary.AccountInformation.compare_ascending(entry_a.get_account_information(),
            entry_b.get_account_information());
    }

    public InboxFolderEntry? get_entry_for_account(Geary.Account account) {
        return folder_entries.get(account);
    }

    public void add_inbox(Application.FolderContext inbox) {
        var account = inbox.folder.account;
        var existing = get_entry_for_account(account);
        if (existing != null) {
            if (existing.folder == inbox.folder) {
                return;
            }
            remove_inbox(account);
        }
        InboxFolderEntry folder_entry = new InboxFolderEntry(inbox);
        graft(get_root(), folder_entry);

        folder_entries.set(account, folder_entry);
        account.information.notify["ordinal"].connect(on_ordinal_changed);
        inbox.folder.properties.notify[Geary.FolderProperties.PROP_NAME_EMAIL_UNREAD]
            .connect(update_unread);
        update_unread();
    }

    public void remove_inbox(Geary.Account account) {
        InboxFolderEntry? entry = folder_entries.get(account);
        if (entry == null) {
            return;
        }

        account.information.notify["ordinal"].disconnect(on_ordinal_changed);
        entry.folder.properties.notify[Geary.FolderProperties.PROP_NAME_EMAIL_UNREAD]
            .disconnect(update_unread);
        prune(entry);
        folder_entries.unset(account);
        update_unread();
        update_has_new();
    }

    internal void update_has_new() {
        bool has_new = false;
        foreach (var entry in this.folder_entries.values) {
            if (entry.is_emphasized()) {
                has_new = true;
                break;
            }
        }
        this.unified.set_has_new(has_new);
    }

    private void update_unread() {
        int unread = 0;
        foreach (var entry in this.folder_entries.values) {
            unread += int.max(0, entry.folder.properties.email_unread);
        }
        this.unified.set_count(unread);
    }

    private void on_ordinal_changed() {
        reorder_all();
    }
}
