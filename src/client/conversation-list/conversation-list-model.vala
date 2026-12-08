/*
 * Copyright © 2022 John Renner <john@jrenner.net>
 * Copyright © 2022 Cédric Bellegarde <cedric.bellegarde@adishatz.org>
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later). See the COPYING file in this distribution.
 */

// Presents conversations from one or more monitors in received-date order.
public class ConversationList.Model : Object, ListModel {
    internal GLib.GenericArray<Geary.App.Conversation> items = new GLib.GenericArray<Geary.App.Conversation>();
    internal bool is_unified { get; private set; }
    internal bool is_loading { get { return !this.scanning.is_empty; } }

    private Gee.HashSet<Geary.App.ConversationMonitor> monitors =
        new Gee.HashSet<Geary.App.ConversationMonitor>();
    private Gee.HashSet<Geary.App.ConversationMonitor> scanning =
        new Gee.HashSet<Geary.App.ConversationMonitor>();
    private uint loaded_timeout = 0;

    internal Model(Geary.App.ConversationMonitor? monitor = null) {
        this.is_unified = (monitor == null);
        if (monitor != null) {
            add_monitor(monitor);
        }
    }

    ~Model() {
        foreach (var monitor in this.monitors) {
            disconnect_monitor(monitor);
        }
        if (this.loaded_timeout != 0) {
            GLib.Source.remove(this.loaded_timeout);
        }
    }

    internal void add_monitor(Geary.App.ConversationMonitor monitor) {
        if (!this.monitors.add(monitor)) {
            return;
        }
        if (this.is_unified && !monitor.is_monitoring) {
            this.scanning.add(monitor);
        }
        monitor.conversations_added.connect(on_conversations_added);
        monitor.conversation_appended.connect(on_conversation_updated);
        monitor.conversation_trimmed.connect(on_conversation_updated);
        monitor.conversations_removed.connect(on_conversations_removed);
        monitor.scan_started.connect(on_scan_started);
        monitor.scan_completed.connect(on_scan_completed);
        if (monitor.size > 0) {
            on_conversations_added(monitor.read_only_view);
        }
    }

    internal void remove_monitor(Geary.App.ConversationMonitor monitor) {
        if (this.monitors.remove(monitor)) {
            disconnect_monitor(monitor);
            var removed = new Gee.ArrayList<Geary.App.Conversation>();
            foreach (var conversation in this.items) {
                if (conversation.base_folder == monitor.base_folder) {
                    removed.add(conversation);
                }
            }
            if (!removed.is_empty) {
                on_conversations_removed(removed);
            }
            finish_scan(monitor);
        }
    }

    private void disconnect_monitor(Geary.App.ConversationMonitor monitor) {
        monitor.conversations_added.disconnect(on_conversations_added);
        monitor.conversation_appended.disconnect(on_conversation_updated);
        monitor.conversation_trimmed.disconnect(on_conversation_updated);
        monitor.conversations_removed.disconnect(on_conversations_removed);
        monitor.scan_started.disconnect(on_scan_started);
        monitor.scan_completed.disconnect(on_scan_completed);
    }

    public signal void conversations_added(bool start);
    public signal void conversations_removed(bool start);
    public signal void conversations_loaded();
    public signal void conversation_updated(Geary.App.Conversation convo);

    private static int compare(Object a, Object b) {
        var first = (Geary.App.Conversation) a;
        var second = (Geary.App.Conversation) b;
        int order = Util.Email.compare_conversation_descending(first, second);
        return order != 0 ? order : strcmp(
            first.base_folder.account.information.id,
            second.base_folder.account.information.id
        );
    }

    // ------------------------
    //  Scanning and load_more
    // ------------------------

    private void on_scan_started(Geary.App.ConversationMonitor source) {
        this.scanning.add(source);
    }

    private void on_scan_completed(Geary.App.ConversationMonitor source) {
        finish_scan(source);
    }

    internal void finish_scan(Geary.App.ConversationMonitor source) {
        this.scanning.remove(source);
        if (!this.is_loading && this.loaded_timeout == 0) {
            this.loaded_timeout = GLib.Timeout.add(100, () => {
                this.loaded_timeout = 0;
                if (!this.is_loading) {
                    conversations_loaded();
                }
                return GLib.Source.REMOVE;
            });
        }
    }

    public bool load_more(int amount) {
        if (this.is_loading) {
            return false;
        }

        bool requested = false;
        foreach (var monitor in this.monitors) {
            if (!this.is_unified ||
                (monitor.is_monitoring && monitor.can_load_more)) {
                monitor.min_window_count += amount;
                requested = true;
            }
        }
        return requested;
    }


    // ------------------------
    // Model
    // ------------------------

    public Object? get_item(uint position) {
        return position < this.items.length ? this.items.get(position) : null;
    }

    public Type get_item_type() {
        return typeof(Geary.App.Conversation);
    }

    public uint get_n_items() {
        return this.items.length;
    }

    private bool insert_conversation(Geary.App.Conversation convo) {
        if (this.items.find(convo, null)) {
            return false;
        }

        // The conversation may be bogus, if so don't do anything
        Geary.Email? last_email = convo.get_latest_recv_email(Geary.App.Conversation.Location.ANYWHERE);

        if (last_email == null) {
            debug("Cannot add conversation: last email is null");
            return false;
        }

        this.items.add(convo);

        return true;
    }

    private GenericArray<uint> conversations_indexes(Gee.Collection<Geary.App.Conversation> conversations) {
        GenericArray<uint> indexes = new GenericArray<uint>();
        uint index;

        foreach (Geary.App.Conversation convo in conversations) {
            if (this.items.find(convo, out index)) {
                indexes.add(index);
            }
        }

        return indexes;
    }

    private void update_added(GenericArray<uint> indexes) {
        indexes.sort((a, b) => {
            return (int) (a > b) - (int) (a < b);
        });

        while (indexes.length > 0) {
            uint? last_index = null;
            uint count = 0;
            foreach (unowned uint index in indexes) {
                if (last_index != null && index > last_index + 1) {
                    break;
                }
                last_index = (int) index;
                count++;
            }
            this.items_changed(indexes[0], 0, count);
            indexes.remove_range(0, count);
        }
    }

    private void update_removed(GenericArray<uint> indexes) {
        indexes.sort((a, b) => {
            return (int) (a < b) - (int) (a > b);
        });

        while (indexes.length > 0) {
            uint? last_index = null;
            uint count = 0;
            foreach (unowned uint index in indexes) {
                if (last_index != null && index < last_index - 1) {
                    break;
                }
                last_index = index;
                count++;
            }
            this.items_changed(last_index, count, 0);
            indexes.remove_range(0, count);
        }
    }

    private void on_conversations_added(Gee.Collection<Geary.App.Conversation> conversations) {
        debug("Adding %d conversations.", conversations.size);

        conversations_added(true);

        var added = 0;
        foreach (Geary.App.Conversation convo in conversations) {
            if (insert_conversation(convo)) {
                added++;
            }
        }
        this.items.sort(compare);

        GenericArray<uint> indexes = conversations_indexes(conversations);
        update_added(indexes);

        conversations_added(false);

        debug("Added %d/%d conversations.", added, conversations.size);
    }

    private void on_conversations_removed(Gee.Collection<Geary.App.Conversation> conversations) {
        GenericArray<uint> indexes = conversations_indexes(conversations);

        debug("Removing %d conversations.", conversations.size);

        conversations_removed(true);

        var removed = 0;
        foreach (Geary.App.Conversation convo in conversations) {
            this.items.remove(convo);
            removed++;
        }

        update_removed(indexes);

        conversations_removed(false);

        debug("Removed %ld/%d conversations.", removed, conversations.size);
    }

    private void on_conversation_updated(Geary.App.ConversationMonitor sender, Geary.App.Conversation convo, Gee.Collection<Geary.Email> emails) {
        conversation_updated(convo);

        uint initial_index;
        if (!this.items.find(convo, out initial_index)) {
            return;
        }

        this.items.sort(compare);

        uint final_index;
        if (!this.items.find(convo, out final_index) || initial_index == final_index) {
            return;
        }

        uint count = initial_index > final_index ?
            initial_index + 1 - final_index :
            final_index + 1 - initial_index;
        this.items_changed(uint.min(initial_index, final_index), count, count);
    }
}
