-- pex: oneffectfinish afeec7ad
-- OnEffectFinish played the shield's destroy or stop animation and waited for its "End" before
-- disabling it. Now OnTick waits for that animation to end.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.shield_anim = rt.string("") -- the animation the shield plays before it goes
	local split_tick = C.__fn.ontick

	function C:OnEffectFinish(Target, Caster)
		world.ActorBase.SetInvulnerable(world.Actor.GetActorBase(Caster), false)
		world.Actor.RemoveSpell(Caster, self.DLC1dunHarkonDrainCloak)
		world.ObjectReference.DisableNoWait(self.DLC1dunHarkonShrineLight, true)
		world.ObjectReference.DisableNoWait(self.DLC1dunHarkonAbsorbFX, true)
		local shield = self.DLC1dunHarkonShadowShieldRef
		if rt.cast(self.HarkonAlias, "DLC1dunHarkonBossBattle").ShieldDestroyed then
			world.ObjectReference.PlaceAtMe(shield, self.DLC1HarkonShieldAurielsBowExplosion)
			self.shield_anim = "DestroyShieldAnim"
		else
			self.shield_anim = "StopEffect"
		end
		world.ObjectReference.PlayAnimation(shield, self.shield_anim)
	end

	function C:OnTick()
		split_tick(self)
		if self.shield_anim == "" or world.ObjectReference.IsAnimRunning(self.DLC1dunHarkonShadowShieldRef, self.shield_anim) then return end
		self.shield_anim = ""
		world.ObjectReference.Disable(self.DLC1dunHarkonShadowShieldRef, false)
	end
end
