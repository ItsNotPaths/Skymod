-- pex: fragment_1 1765f7d7
-- The ambush waited for PlayerWerewolfChangeScript.ShiftBack before it took the controls and set
-- the bounty. It now waits in "ShiftingBack" until the werewolf's `back` run is Idle.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	local ShiftingBack = rt.state(C, "ShiftingBack")

	local function werewolf(self) return rt.cast(self.PlayerWerewolfQuest, "PlayerWerewolfChangeScript") end

	local function arrest(self)
		local p = world.Game.GetPlayer()
		if world.Quest.IsRunning(self.DLC1PlayerVampireQuest) then world.Spell.Cast(self.DLC1RevertForm, p, p) end
		world.Game.DisablePlayerControls()
		world.Faction.ModCrimeGold(self.HaafingarFaction, 1500)
	end

	function C:Fragment_1()
		if not world.Quest.IsRunning(self.PlayerWerewolfQuest) then return arrest(self) end
		self:GotoState("ShiftingBack")
		rt.call(werewolf(self), "ShiftBack")
		self:OnTick()
	end

	function ShiftingBack:Fragment_1() end -- a run is under way

	function ShiftingBack:OnTick()
		if werewolf(self).back.name ~= "Idle" then return end
		self:GotoState("")
		arrest(self)
	end
end
