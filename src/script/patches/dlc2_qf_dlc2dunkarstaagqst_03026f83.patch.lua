-- pex: fragment_1 a152a9d7
-- pex: fragment_2 03f5862b
-- The static-skull twin of dlc2_qf_dlc2dunkarstaagqst_020247f8: fragment_1 walks the same bone-FX
-- chain but ends by placing and enabling Karstaag (no battle trigger here); fragment_2 has no
-- throne furniture or battle trigger to touch. No existing OnTick on this class.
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
		rt.call(self.alias_karstaagskullstatic, "TryToEnable")
		world.Sound.Play(self.ambrumbleshake, player)
		self.frag1cur = world.ReferenceAlias.GetReference(self.alias_karstaagskullstatic)
		self.frag1, self.frag1T = Frag1.Chain, 0.0
	end

	function C:fragment_2()
		if self.frag2 ~= Frag2.Idle then return end -- a run happens once
		local player = world.Game.GetPlayer()
		local karstaag = world.ReferenceAlias.GetReference(self.alias_karstaag)
		world.VisualEffect.Play(self.targetvfx, karstaag, 4, player)
		world.VisualEffect.Play(self.castervfx, player, 4, karstaag)
		world.EffectShader.Play(self.targetfxs, karstaag, 4)
		world.EffectShader.Play(self.casterfxs, player, 4)
		self.frag2, self.frag2T = Frag2.Waiting, 3.0
	end

	function C:OnTick()
		if self.frag1 == Frag1.Chain then
			if self.frag1cur == nil then
				self.frag1, self.frag1T = Frag1.Settle, 2.0
			elseif self.frag1T <= 0 then
				rt.call(rt.cast(self.frag1cur, "dlc2dunkarstaagbonefxscript"), "TriggerBones")
				self.frag1cur = world.ObjectReference.GetLinkedRef(self.frag1cur)
				self.frag1T = self.frag1T + 0.1
			end
		elseif self.frag1 == Frag1.Settle and self.frag1T <= 0 then
			world.Game.ShakeController(0.75, 0.75, 3)
			world.Game.ShakeCamera(nil, 0.5, 3)
			world.Sound.Play(self.ambrumbleshake, world.Game.GetPlayer())
			local karstaagRef = world.ReferenceAlias.GetReference(self.alias_karstaag)
			if karstaagRef then
				world.ObjectReference.PlaceAtMe(karstaagRef, self.summontargetfxactivator)
				world.ObjectReference.Enable(karstaagRef, true)
			end
			self.frag1 = Frag1.Idle
		end

		if self.frag2 == Frag2.Waiting and self.frag2T <= 0 then
			local player = world.Game.GetPlayer()
			world.Actor.AddSpell(player, self.dlc2conjurekarstaag, true)
			local ref = rt.cast(world.ReferenceAlias.GetReference(self.alias_karstaag), "dlc2dunkarstaagghostscript")
			if ref then rt.call(ref, "DissolveKarstaag") end
			self.frag2 = Frag2.Idle
		end
	end
end
