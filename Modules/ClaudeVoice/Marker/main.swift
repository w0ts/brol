import Foundation

// Claude Voice's scripts ask `pgrep -x "Claude Voice"` whether something answers them. Inside Brol this process,
// built under that name, is the answer. It lives exactly as long as Brol keeps the pipe to it open, so it goes
// when the module is switched off and when Brol dies, however it dies.
while !FileHandle.standardInput.availableData.isEmpty {}
