-- pex: vampirechange 4372a7c1
-- pex: vampirefeed 0d54825b
-- pex: vampireprogression 380069a0 7d4092b2
-- VampireProgression hid stages 2-4 behind a 2 s crossfade before it swapped the spells.
-- VampireChange and VampireFeed each waited under a 2 s crossfade (Change then 1 s more).
-- Each is now a run stepped by OnTick in "Busy". Callers wait while `prog` or `change` is not Idle.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Prog = rt.sequence("Idle", "Fading")
	C.Change = rt.sequence("Idle", "Hiding", "Settling")
	C.Feed = rt.sequence("Idle", "Hiding")
	local P, Ch, Fe = C.Prog, C.Change, C.Feed
	local v = C.__vars
	v.prog, v.prog_t = P.Idle, rt.timer(0.0)
	v.prog_player = rt.form("Actor")
	v.prog_want = rt.int(0)                  -- the stage the player's powers should match
	v.change, v.change_t = Ch.Idle, rt.timer(0.0)
	v.change_target = rt.form("Actor")
	v.feed, v.feed_t = Fe.Idle, rt.timer(0.0)
	v.TickRate = rt.float(0.1)
	local Busy = rt.state(C, "Busy")

	local RACES = { "Argonian", "Breton", "DarkElf", "HighElf", "Imperial", "Khajiit", "Nord", "Orc", "Redguard", "WoodElf" }
	local DISEASES = { "BoneBreakFever", "BrainRot", "Rattles", "Rockjoint", "Witbane", "PorphyricHemophelia", "Ataxia" }

	local function player() return world.Game.GetPlayer() end
	local function busy(self)
		if self:GetState() ~= "Busy" then self:GotoState("Busy") end
	end
	local function remove_crossfade() world.ImageSpaceModifier.RemoveCrossFade() end

	-- Stages 2-4 replace the lower stages' spells; stage 1 replaces all the others.
	local function others(n)
		if n == 1 then return { 2, 3, 4 } end
		local t = {}
		for k = 1, n - 1 do t[#t + 1] = k end
		return t
	end

	local function swap_spells(self, p, n)
		local function s(name, k) return self[name .. "0" .. k] end
		local drain = s("VampireDrain", n)
		if n == 1 then
			world.Actor.AddSpell(p, self.ABVampireSkills, false)
			world.Actor.AddSpell(p, self.ABVampireSkills02, false)
		end
		for _, k in ipairs(others(n)) do
			world.Actor.RemoveSpell(p, s("AbVampire", k))
			world.Actor.RemoveSpell(p, self["AbVampire0" .. k .. "b"])
		end
		world.Actor.AddSpell(p, s("AbVampire", n), false)
		world.Actor.AddSpell(p, self["AbVampire0" .. n .. "b"], false)
		world.Actor.AddSpell(p, drain, false)
		for hand = 0, 1 do
			for _, k in ipairs(others(n)) do
				if world.Actor.GetEquippedSpell(p, hand) == s("VampireDrain", k) then world.Actor.EquipSpell(p, drain, hand) end
			end
		end
		for _, k in ipairs(others(n)) do
			world.Actor.RemoveSpell(p, s("VampireDrain", k))
			world.Actor.RemoveSpell(p, s("VampireRaiseThrall", k))
			world.Actor.RemoveSpell(p, s("VampireSunDamage", k))
		end
		world.Actor.AddSpell(p, s("VampireRaiseThrall", n), false)
		world.Actor.AddSpell(p, s("VampireSunDamage", n), false)
		if n == 1 then
			world.Actor.RemoveSpell(p, self.VampireCharm)
			world.Actor.RemoveSpell(p, self.VampireInvisibilityPC)
		elseif n == 2 then
			world.Actor.AddSpell(p, self.VampireCharm)
		elseif n == 4 then
			world.Actor.AddSpell(p, self.VampireInvisibilityPC)
		end
	end

	-- A call during a fade changes the stage that fade ends on.
	function C:VampireProgression(Player, VampireStage)
		self.prog_player, self.prog_want = Player, VampireStage
		if VampireStage == 1 then return swap_spells(self, Player, 1) end -- no wait; runs even mid-fade
		if self.prog ~= P.Idle then return end
		if VampireStage < 2 or VampireStage > 4 then return end
		self.prog = P.Fading
		self.prog_t = 2.0
		busy(self)
		world.ImageSpaceModifier.ApplyCrossFade(self.VampireTransformIncreaseISMD, 2.0)
	end

	local function prog_tick(self)
		if self.prog ~= P.Fading or self.prog_t > 0 then return end
		self.prog = P.Idle
		remove_crossfade()
		if self.prog_want >= 1 and self.prog_want <= 4 then swap_spells(self, self.prog_player, self.prog_want) end
	end

	function C:VampireChange(Target)
		if self.change ~= Ch.Idle then return end
		self.change = Ch.Hiding
		self.change_t = 2.0
		self.change_target = Target
		busy(self)
		world.Game.DisablePlayerControls()
		world.EffectShader.Play(self.VampireChangeFX, Target)
		world.ImageSpaceModifier.ApplyCrossFade(self.VampireTransformIncreaseISMD, 2.0)
		local marker = world.ObjectReference.PlaceAtMe(Target, self.Xmarker)
		world.Sound.Play(self.MAGVampireTransform01, marker)
		if marker then world.ObjectReference.Disable(marker) end
	end

	local function turn(self, target)
		remove_crossfade()
		world.EffectShader.Stop(self.VampireChangeFX, target)
		local race = world.ActorBase.GetRace(world.Actor.GetActorBase(target))
		for _, name in ipairs(RACES) do
			if race == self[name .. "Race"] then
				self.CureRace = race
				world.Actor.SetRace(target, self[name .. "RaceVampire"])
				break
			end
		end
		for _, prefix in ipairs({ "Disease", "TrapDisease" }) do
			for _, name in ipairs(DISEASES) do world.Actor.RemoveSpell(target, self[prefix .. name]) end
		end
		self.VampireStatus = 1
		self:VampireProgression(player(), 1)
		world.Form.RegisterForUpdateGameTime(self, 12)
		self.LastFeedTime = world.GlobalVariable.GetValue(self.GameDaysPassed)
		world.GlobalVariable.SetValue(self.PlayerIsVampire, 1)
	end

	local function change_tick(self)
		if self.change == Ch.Idle or self.change_t > 0 then return end
		local target = self.change_target
		if self.change == Ch.Hiding then
			self.change = Ch.Settling
			self.change_t = self.change_t + 1.0
			return turn(self, target)
		end
		self.change = Ch.Idle
		world.Game.EnablePlayerControls()
		if world.Quest.IsStageDone(self.VC01, 200) then world.Quest.SetCurrentStageID(self.VC01, 25) end
		world.Actor.SendVampirismStateChanged(target, true)
	end

	function C:VampireFeed()
		if self.feed ~= Fe.Idle then return end
		self.feed = Fe.Hiding
		self.feed_t = 2.0
		busy(self)
		world.ImageSpaceModifier.ApplyCrossFade(self.VampireTransformDecreaseISMD, 2.0)
	end

	local function feed_tick(self)
		if self.feed ~= Fe.Hiding or self.feed_t > 0 then return end
		self.feed = Fe.Idle
		remove_crossfade()
		world.Game.IncrementStat("Necks Bitten")
		world.Message.Show(self.VampireFeedMessage)
		world.GlobalVariable.SetValue(self.VampireFeedReady, 0)
		self.LastFeedTime = world.GlobalVariable.GetValue(self.GameDaysPassed)
		self.VampireStatus = 1
		local p = player()
		self:VampireProgression(p, 1)
		world.Actor.RemoveFromFaction(p, self.VampirePCFaction)
		world.Actor.SetAttackActorOnSight(p, false)
		self.CrimeFactions = self.DLC1CrimeFactions
		for i = 0, world.FormList.GetSize(self.CrimeFactions) - 1 do
			local ref = rt.cast(world.FormList.GetAt(self.CrimeFactions, i), "Faction")
			if ref then world.Faction.SetPlayerEnemy(ref, false) end
		end
		world.Form.UnregisterForUpdateGameTime(self)
		world.Form.RegisterForUpdateGameTime(self, 12)
	end

	function Busy:OnTick()
		prog_tick(self)
		change_tick(self)
		feed_tick(self)
		if self.prog == P.Idle and self.change == Ch.Idle and self.feed == Fe.Idle then self:GotoState("") end
	end
end
