-- pex: endsequenceactive.onbeginstate cbb8d9c6
-- OnBeginState polled every 1 s until all draugr were dead or the cell unloaded; each pass could
-- run up to four phases in turn (each phase a fixed activate/wait list, with an extra pause first
-- if the player or the companion was badly hurt at the moment the phase started). Now a step index
-- per phase plus an outer scan index (dcNext: which phase to check next in the current pass) walk
-- the same shape in OnTick. lastDraugrKilled was trace-only in Papyrus and is dropped.
local rt = require('skymod.rt')
local world = require('skymod.world')

local function hurt(a) return a and world.Actor.GetActorValuePercentage(a, "health") < 0.25 end

local function phase_wait(self, amount)
	local observer = self.C01Script and rt.get(self.C01Script, "Observer")
	local companion = observer and world.ReferenceAlias.GetReference(observer)
	if hurt(world.Game.GetPlayer()) or hurt(companion) then return amount end
	return 0.0
end

local function act(name) return function(self) world.ObjectReference.Activate(self[name], self) end end

local PHASE = {
	{
		{ wait = function(self) return phase_wait(self, 7.0) end, fn = act("draugr05") },
		{ wait = 2.0, fn = act("draugr12") },
		{ wait = 1.0, fn = act("draugr16") },
	},
	{
		{ wait = function(self) return phase_wait(self, 5.0) end, fn = act("draugr03") },
		{ wait = 2.0, fn = act("draugr07") },
		{ wait = 1.0, fn = act("draugr10") },
		{ wait = 3.0, fn = act("draugr13") },
		{ wait = 5.0, fn = act("draugr15") },
	},
	{
		{ wait = function(self) return phase_wait(self, 7.0) end, fn = act("draugr01") },
		{ wait = 1.0, fn = act("draugr06") },
		{ wait = 2.0, fn = act("draugr09") },
		{ wait = 3.0, fn = act("draugr02") },
		{ wait = 3.0, fn = act("draugr14") },
	},
	{
		{ wait = function(self) return phase_wait(self, 7.0) end, fn = act("draugr04") },
		{ wait = 1.0, fn = act("draugr08") },
		{ wait = 5.0, fn = act("draugr11") },
		{ wait = 1.0, fn = act("draugr17") },
		{ wait = 1.0, fn = act("bossDraugr") },
	},
}
local PHASE_BOOL = { "phaseOne", "phaseTwo", "phaseThree", "phaseFour" }
local PHASE_READY = { [2] = "phaseTwoReady", [3] = "phaseThreeReady", [4] = "phaseFourReady" }

return function(C)
	C.__vars.dcPhase = rt.int(0) -- 0 idle/scanning, 1-4 stepping that phase
	C.__vars.dcStep = rt.int(0)
	C.__vars.dcNext = rt.int(0) -- 0: re-check the while-condition; 1-5: resume the phase scan here
	C.__vars.dcT = rt.timer(0.0)
	local EndSeq = rt.state(C, "endSequenceActive")

	function EndSeq:OnBeginState()
		self.C01Script = rt.cast(self.C01, "c01questscript")
		rt.call(self.OpenDoor, "SetOpen", false)
		world.ObjectReference.Lock(self.OpenDoor)
		world.ObjectReference.SetLockLevel(self.OpenDoor, 5)
		world.ObjectReference.Enable(self.LockedDoor)
		world.ObjectReference.Disable(self.OpenDoor)
		self.dcPhase, self.dcNext = 0, 0
		self.dcT = 0.0 -- fresh run: dcT idled since the ref's instance was created
		self:OnTick()
	end

	function EndSeq:OnTick()
		if self.dcT > 0 then return end
		if self.dcPhase > 0 then
			local steps = PHASE[self.dcPhase]
			local s = steps[self.dcStep]
			s.fn(self)
			self.dcStep = self.dcStep + 1
			local nxt = steps[self.dcStep]
			if nxt then
				self.dcT = self.dcT + (type(nxt.wait) == "function" and nxt.wait(self) or nxt.wait)
			else
				self.dcPhase = 0 -- steps done; resume the scan from dcNext at once
			end
			return
		end
		if self.dcNext == 0 then
			if self.draugrKilled >= self.totalDraugr or not self.isLoaded then
				world.ObjectReference.Activate(self.lastDraugr, self)
				self:GotoState("endSequenceComplete")
				world.ObjectReference.Enable(self.OpenDoor)
				world.ObjectReference.Disable(self.LockedDoor)
				return
			end
			self.dcNext = 1
			self.dcT = self.dcT + 1.0
			return
		end
		for i = self.dcNext, 4 do
			local flag, ready = PHASE_BOOL[i], PHASE_READY[i]
			if self[flag] and (not ready or self.draugrKilled >= self[ready]) then
				self[flag] = false
				self.dcPhase = i
				self.dcStep = 1
				self.dcNext = i + 1
				local w = PHASE[i][1].wait
				self.dcT = self.dcT + (type(w) == "function" and w(self) or w)
				return
			end
		end
		self.dcNext = 0 -- scanned to the end; the next tick re-checks the while-condition
	end
end
