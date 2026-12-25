// Copie un texte, puis le marque confidentiel un instant plus tard.
import AppKit

let board = NSPasteboard.general
let mark = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
board.clearContents()
board.setString("Secret marqué après", forType: .string)
usleep(50_000)
board.addTypes([mark], owner: nil)
board.setString("", forType: mark)
