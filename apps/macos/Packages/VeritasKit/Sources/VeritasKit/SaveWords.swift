/// What a dialog says when a press of Save stopped before saving anything.
public enum SaveWords {
	/// `button` is `nil` where the buttons are named after figures, because they can be other ones by now.
	public static func stopped(_ stop: SaveBeingChecked.Stop, on button: String?) -> String {
		switch (stop, button) {
		case (.unread, let button?): "Something new appeared above as you pressed \(button), so we haven't changed anything yet. Press \(button) again to go ahead."
		case (.unread, nil): "Something new appeared above as we went to save, so we haven't changed anything yet. Read it, then go ahead below."
		case (.edited, let button?): "You edited this after pressing \(button), so we haven't changed anything yet. Press \(button) again when it's ready."
		case (.edited, nil): "You edited this as we went to save it, so we haven't changed anything yet. Go ahead below when it's ready."
		}
	}
}
