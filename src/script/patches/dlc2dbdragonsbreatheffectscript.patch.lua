-- pex: onanimationevent e54d074d
-- BeginCastLeft armed the dragon arms and, 1 s later, spawned the dragons. Now a timer holds the
-- second. As in Papyrus, a RitualSpellOut in that second does not stop the spawn.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.spawn_t = rt.timer_off()
	local split_tick = C.__fn.ontick

	local function disarm(self)
		local player = world.Game.GetPlayer()
		world.Actor.UnequipItem(player, self.dragonArms, true, true)
		world.EffectShader.Stop(self.dragonArmsFX, player)
		self.DRAGONSUMMON = false
		self:deSpawnDragons()
	end

	function C:OnAnimationEvent(akSource, asEventName)
		if asEventName == "RitualSpellOut" or asEventName == "EnableBumper" then
			disarm(self)
		elseif asEventName == "BeginCastLeft" then
			local player = world.Game.GetPlayer()
			world.Actor.EquipItem(player, self.dragonArms, false, true)
			world.EffectShader.Play(self.dragonArmsFX, player)
			self.DRAGONSUMMON = true
			self.spawn_t = 1.0
		end
	end

	function C:OnTick()
		split_tick(self)
		if self.spawn_t == nil or self.spawn_t > 0 then return end
		self.spawn_t = nil
		if self.bSPAWNDRAGONS then self:spawnDragons() end
	end
end
