-- pex: checkbystanders 73018442 c188c3e7
-- pex: checkbystanderssendalarmandstopquest 8ca90d17 7120fab4
-- CheckBystanders scanned the alias array, double-checking IsDetectedBy 0.25 s apart per
-- bystander (the first check primes detection between non-hostiles and is discarded). It is
-- callable on its own, so it starts (or reads) the scan and returns the last known answer.
-- CheckBystandersSendAlarmAndStopQuest starts the scan and waits for the fact instead of the call
-- returning.
local rt = require('skymod.rt')
local world = require('skymod.world')

local Scan = rt.sequence("Idle", "Checking", "Done")
local Alarm = rt.sequence("Idle", "AwaitingScan")

return function(C)
	C.__vars.scan = Scan.Idle
	C.__vars.scanT = rt.timer(0.0)
	C.__vars.scanIdx = rt.int(0)
	C.__vars.scanWaiting = rt.bool(false)
	C.__vars.scanCares = rt.bool(false)
	C.__vars.scanActor = rt.form("Actor")
	C.__vars.alarm = Alarm.Idle
	C.__vars.durationRT = rt.float(0.0)
	C.__vars.victimRef = rt.form("Actor")
	C.__vars.TickRate = rt.float(0.1)

	function C:CheckBystanders()
		if self.scan == Scan.Idle then
			self.scan, self.scanIdx, self.scanWaiting, self.scanCares = Scan.Checking, 0, false, false
		end
		return self.scanCares
	end

	local function tick_scan(self)
		if self.scanT > 0 then return end
		local player = world.Game.GetPlayer()
		if self.scanWaiting then
			if world.Actor.IsDetectedBy(player, self.scanActor) then
				self.scan, self.scanCares = Scan.Done, true
				return
			end
			self.scanIdx, self.scanWaiting = self.scanIdx + 1, false
			return
		end
		if self.scanIdx >= rt.alen(self.bystanderaliasarray) then
			self.scan, self.scanCares = Scan.Done, false
			return
		end
		local bystander = rt.aget(self.bystanderaliasarray, self.scanIdx)
		local actor = bystander and world.ReferenceAlias.GetReference(bystander)
		if not actor then
			self.scan, self.scanCares = Scan.Done, false
			return
		end
		self.scanActor = actor
		world.Actor.IsDetectedBy(player, actor) -- the discarded priming check
		self.scanT, self.scanWaiting = 0.25, true
	end

	function C:CheckBystandersSendAlarmAndStopQuest()
		if self.alarm ~= Alarm.Idle then return end -- a run happens once
		local now = world.Utility.GetCurrentGameTime()
		local duration = now - world.GlobalVariable.GetValue(self.dlc1vampirefeedstarttime)
		self.durationRT = (duration / (24 * 60 * 60)) * world.GlobalVariable.GetValue(self.timescale)
		self.victimRef = world.ReferenceAlias.GetReference(self.victim)
		self:CheckBystanders()
		self.alarm = Alarm.AwaitingScan
	end

	function C:OnTick()
		if self.scan == Scan.Checking then tick_scan(self) end
		if self.alarm == Alarm.AwaitingScan and self.scan == Scan.Done then
			if self.scanCares and self.durationRT <= 30 then
				local faction = self.victimRef and world.Actor.GetCrimeFaction(self.victimRef)
				if faction then world.Faction.SendAssaultAlarm(faction) end
			end
			world.Quest.Stop(self)
			self.alarm, self.scan = Alarm.Idle, Scan.Idle
		end
	end
end
