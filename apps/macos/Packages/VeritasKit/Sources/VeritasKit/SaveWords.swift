/// What a dialog says when a press of Save stopped before saving anything.
public enum SaveWords {
	/// `button` is `nil` where the buttons are named after figures, because they can be other ones by now.
	public static func stopped(_ stop: SaveBeingChecked.Stop, on button: String?) -> String {
		switch (stop, button) {
		case (.missing(let missing), _): missing.says
		case (.unread, let button?): "Something new appeared as you pressed \(button), so we changed nothing. Read it, then press \(button) again."
		case (.unread, nil): "Something new appeared as you went ahead, so we changed nothing. Read it before you go ahead again."
		case (.edited, let button?): "You edited this after pressing \(button), so we changed nothing. Press \(button) again when it's ready."
		case (.edited, nil): "You edited this before we could save it, so we changed nothing. Go ahead again when it's ready."
		}
	}
}
