-- pex: fragment_1 64a69a1f
-- pex: fragment_2 9379d7b7
-- Fragment_1 walked the linked-ref chain of bone FX (0.1 s per link, a fact: the current ref),
-- waited 2 s, then started the battle. Fragment_2 played the absorb VFX, waited 3 s, then gave
-- the spell and enabled the throne. No existing OnTick on this class.
local rt = require('skymod.rt')
local world = require('skymod.world')

local Frag1 = rt.sequence("Idle", "Chain", "Settle")
local Frag2 = rt.sequence("Idle", "Waiting")

return function(C)
	C.__vars.frag1 = Frag1.Idle
	C.__vars.frag1T = rt.timer(0.0)
	C.__vars.frag1cur = rt.form("ObjectReference")
	C.__vars.frag2 = Frag2.Idle
	C.__vars.frag2T = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.05)

	function C:fragment_1()
		if self.frag1 ~= Frag1.Idle then return end -- a run happens once
		local player = world.Game.GetPlayer()
		world.ObjectReference.RemoveItem(player, world.ReferenceAlias.GetReference(self.alias_karstaagskullitem))
		rt.call(self.alias_karstaagskullonthrone, "TryToEnable")
		world.Sound.Play(self.ambrumbleshake, player)
		self.frag1cur = world.ReferenceAlias.GetReference(self.alias_karstaagskullonthrone)
		self.frag1, self.frag1T = Frag1.Chain, 0.0
	end

	function C:fragment_2()
		if self.frag2 ~= Frag2.Idle then return end -- a run happens once
		local player = world.Game.GetPlayer()
		local karstaag = world.ReferenceAlias.GetReference(self.alias_karstaag)
		rt.call(rt.cast(self.karstaagbattletrigger, "dlc2dunkarstaagbattletriggerscript"), "KarstaagKilled")
		world.VisualEffect.Play(self.targetvfx, karstaag, 4, player)
		world.VisualEffect.Play(self.castervfx, player, 4, karstaag)
		world.EffectShader.Play(self.targetfxs, karstaag, 4)
		world.EffectShader.Play(self.casterfxs, player, 4)
		self.frag2, self.frag2T = Frag2.Waiting, 3.0
	end

	function C:OnTick()
		if self.frag1 == Frag1.Chain and self.frag1T <= 0 then
			if self.frag1cur == nil then
				self.frag1, self.frag1T = Frag1.Settle, 2.0
			else
				rt.call(rt.cast(self.frag1cur, "dlc2dunkarstaagbonefxscript"), "TriggerBones")
				self.frag1cur = world.ObjectReference.GetLinkedRef(self.frag1cur)
				self.frag1T = self.frag1T + 0.1
			end
		elseif self.frag1 == Frag1.Settle and self.frag1T <= 0 then
			world.Game.ShakeController(0.75, 0.75, 3)
			world.Game.ShakeCamera(nil, 0.5, 3)
			world.Sound.Play(self.ambrumbleshake, world.Game.GetPlayer())
			rt.call(rt.cast(self.karstaagbattletrigger, "dlc2dunkarstaagbattletriggerscript"), "StartBattle")
			self.frag1 = Frag1.Idle
		end

		if self.frag2 == Frag2.Waiting and self.frag2T <= 0 then
			local player = world.Game.GetPlayer()
			world.Actor.AddSpell(player, self.dlc2conjurekarstaag, true)
			local ref = rt.cast(world.ReferenceAlias.GetReference(self.alias_karstaag), "dlc2dunkarstaagghostscript")
			if ref then rt.call(ref, "DissolveKarstaag") end
			world.ObjectReference.Enable(self.dlc2dunkarstaagthronefurniture)
			self.frag2 = Frag2.Idle
		end
	end
end
