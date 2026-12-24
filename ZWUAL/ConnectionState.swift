/// Connection state of the app; drives the menu bar icon and what a left click does.
enum ConnectionState {
    case disconnected
    case connecting
    case connected
    case failed
}
