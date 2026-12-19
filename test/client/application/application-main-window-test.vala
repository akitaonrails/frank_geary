/*
 * Copyright 2026 FrankGeary contributors
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later). See the COPYING file in this distribution.
 */

class Application.MainWindowTest : TestCase {


    public MainWindowTest() {
        base("Application.MainWindowTest");
        add_test("mouse_back_button_filtering", mouse_back_button_filtering);
        add_test("mouse_back_unfolded_window", mouse_back_unfolded_window);
        add_test("mouse_back_conversation_viewer", mouse_back_conversation_viewer);
        add_test("mouse_back_inner_leaflet_states", mouse_back_inner_leaflet_states);
        add_test(
            "empty_folder_state_deferred_while_loading",
            empty_folder_state_deferred_while_loading
        );
    }

    public void mouse_back_button_filtering() throws GLib.Error {
        assert_true(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_SIDE,
            true,
            MainWindow.CONVERSATION_VIEWER,
            true,
            false,
            true
        ));
        assert_true(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_BACK,
            true,
            MainWindow.CONVERSATION_VIEWER,
            true,
            false,
            true
        ));

        // Primary, middle, secondary, scroll wheel (4-7), and forward/extra (9-10) must not navigate back
        uint[] non_back_buttons = { 0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 12 };
        foreach (uint button in non_back_buttons) {
            assert_false(MainWindow.should_navigate_back_on_mouse_button(
                button,
                true,
                MainWindow.CONVERSATION_VIEWER,
                true,
                false,
                true
            ));
        }
    }

    public void mouse_back_unfolded_window() throws GLib.Error {
        // Unfolded wide windows never trigger focus_previous_pane() on mouse back
        assert_false(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_SIDE,
            false,
            MainWindow.CONVERSATION_VIEWER,
            false,
            true,
            true
        ));
        assert_false(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_BACK,
            false,
            MainWindow.INNER_LEAFLET,
            true,
            true,
            true
        ));
    }

    public void mouse_back_conversation_viewer() throws GLib.Error {
        // Folded outer leaflet on conversation viewer navigates back whether
        // inner leaflet is folded or not, and whether folder sidebar is hidden or shown
        assert_true(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_SIDE,
            true,
            MainWindow.CONVERSATION_VIEWER,
            false,
            false,
            true
        ));
        assert_true(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_SIDE,
            true,
            MainWindow.CONVERSATION_VIEWER,
            true,
            false,
            false
        ));
    }

    public void mouse_back_inner_leaflet_states() throws GLib.Error {
        // Folded inner leaflet on conversation list with visible folder sidebar navigates back to folders
        assert_true(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_SIDE,
            true,
            MainWindow.INNER_LEAFLET,
            true,
            true,
            true
        ));

        // Hidden folder sidebar has no pane to go back to from conversation list
        assert_false(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_SIDE,
            true,
            MainWindow.INNER_LEAFLET,
            true,
            true,
            false
        ));

        // Unfolded inner leaflet shows folder + conversation lists side-by-side (no back button)
        assert_false(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_SIDE,
            true,
            MainWindow.INNER_LEAFLET,
            false,
            true,
            true
        ));

        // Already at leftmost folder list pane (is_conversation_list_shown == false)
        assert_false(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_SIDE,
            true,
            MainWindow.INNER_LEAFLET,
            true,
            false,
            true
        ));

        // Null visible child name is safely ignored
        assert_false(MainWindow.should_navigate_back_on_mouse_button(
            MainWindow.MOUSE_BUTTON_SIDE,
            true,
            null,
            true,
            false,
            true
        ));
    }

    public void empty_folder_state_deferred_while_loading() throws GLib.Error {
        // Non-empty folder still opening or loading conversations stays on loading view
        assert_true(MainWindow.should_defer_empty_folder_state(
            Geary.Folder.SpecialUse.INBOX, 120, true, false
        ));
        assert_true(MainWindow.should_defer_empty_folder_state(
            Geary.Folder.SpecialUse.INBOX, 120, false, true
        ));

        // Once both folder open and monitor loading complete, empty state may render
        assert_false(MainWindow.should_defer_empty_folder_state(
            Geary.Folder.SpecialUse.INBOX, 120, false, false
        ));

        // Truly empty folders (email_total == 0) and SEARCH folders never defer
        assert_false(MainWindow.should_defer_empty_folder_state(
            Geary.Folder.SpecialUse.INBOX, 0, true, true
        ));
        assert_false(MainWindow.should_defer_empty_folder_state(
            Geary.Folder.SpecialUse.SEARCH, 10, true, true
        ));
    }

}
