/// Only a browser tab can be closed out from under a call.
void setCallLeaveGuard(bool on) {}

/// Whether [setCallLeaveGuard] is on.
bool get callLeaveGuarded => false;
