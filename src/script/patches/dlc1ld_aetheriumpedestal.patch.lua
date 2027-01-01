-- pex: ready.onactivate 6b0d9bde
-- pex: referenceattach c1cec1a7 cfd2abb6
-- Placing shards played the crest's animation for each and waited for it; taking the crest did
-- the same. ReferenceAttach waited up to about 25 s for the crest's 3D, then replayed every
-- animation up to animState, each after the last. Now OnTick polls the crest's animation;
-- `crest_anim` is the one playing for an activation, `replay` the next one to replay.
local rt = require('skymod.rt')
local world = require('skymod.world')

local REPLAY = { { 2, "crest01" }, { 3, "crest02" }, { 4, "crest03" }, { 5, "crest04" }, { 6, "take" }, { 6, "open" } }

return function(C)
	C.__vars.crest_anim = rt.string("")
	C.__vars.replay = rt.int(-1) -- -1 idle, 0 waiting for 3D, 1..6 the replay step whose animation plays
	C.__vars.replay_sw = rt.stopwatch(0.0)
	C.__vars.TickRate = rt.float(0.1)
	local Ready, Animating = rt.state(C, "Ready"), rt.state(C, "Animating")

	local function player() return world.Game.GetPlayer() end
	local function crest(self) return world.ReferenceAlias.GetReference(self.CrestPedestal) end

	local function crest_playing(self, anim)
		local ref = crest(self)
		return ref and world.ObjectReference.IsAnimRunning(ref, anim)
	end

	local function play(self, anim)
		self.crest_anim = anim
		local ref = crest(self)
		if ref then world.ObjectReference.PlayAnimation(ref, anim) end
	end

	-- the next shard the player can place, as the four ifs of one activation pass
	local function next_shard(self)
		local n = self.animState
		if n < 1 or n > 4 then return false end
		local shard = world.ReferenceAlias.GetReference(self["Shard" .. n])
		if world.ObjectReference.GetItemCount(player(), shard) < 1 then return false end
		world.ObjectReference.RemoveItem(player(), shard, 1)
		play(self, "crest0" .. n)
		self.hasPerformedAction = true
		return true
	end

	local function done(self)
		self.crest_anim = ""
		self:GotoState("Ready")
	end

	function Ready:OnActivate(akActivator)
		if akActivator ~= player() then return end
		self:GotoState("Animating")
		self.hasPerformedAction = false
		if self.animState < 5 then
			if next_shard(self) then return end
			world.Message.Show(self.DLC1LD_PedestalFailMessage)
			return done(self)
		end
		local katria = world.ReferenceAlias.GetReference(self.Katria)
		if self.animState == 5 and not world.Actor.IsInCombat(player()) and not (katria and world.Actor.IsInCombat(katria)) then
			self:TryToDisable()
			world.Quest.SetCurrentStageID(self.DLC1LD, 179)
			play(self, "take")
			self.hasPerformedAction = true
			return
		end
		world.Message.Show(self.DLC1LD_PedestalFailCombatMessage)
		done(self)
	end

	local function activation_tick(self)
		local anim = self.crest_anim
		if anim == "" or crest_playing(self, anim) then return end
		if anim == "take" then
			world.Quest.SetCurrentStageID(self.DLC1LD, 180)
			self.animState = 6
			return done(self)
		end
		self.animState = self.animState + 1
		if self.animState == 5 then world.Quest.SetCurrentStageID(self.DLC1LD, 175) end
		if self.animState < 5 and next_shard(self) then return end
		done(self)
	end

	function C:ReferenceAttach()
		if not crest(self) or not world.Quest.IsRunning(self.DLC1LD) then return end
		self.replay = 0
		self.replay_sw = 0.0
		self:OnTick()
	end

	local function replay_tick(self)
		if self.replay == -1 then return end
		if self.replay == 0 then
			if self.replay_sw > 25.25 then -- only the timeout aborts; the wait's own end falls through
				self.replay = -1
				return
			end
			if crest(self) and world.Quest.IsRunning(self.DLC1LD) and not world.ObjectReference.Is3DLoaded(crest(self)) then return end
		elseif crest_playing(self, REPLAY[self.replay][2]) then
			return
		end
		while self.replay < #REPLAY do
			self.replay = self.replay + 1
			local step = REPLAY[self.replay]
			if self.animState >= step[1] then
				local ref = crest(self)
				if ref then world.ObjectReference.PlayAnimation(ref, step[2]) end
				return
			end
		end
		self.replay = -1
	end

	function C:OnTick() replay_tick(self) end

	function Animating:OnTick()
		activation_tick(self)
		replay_tick(self)
	end
end
