-- The Reanimate archetype: a dead target rises and fights for the caster until the effect ends,
-- then dies again. The level cap is the effect's own magichit.
local rt = require('skymod.rt')
local world = require('skymod.world')
local C = rt.class("ArchetypeReanimate", nil)
C.__vars = { raised = rt.form("Actor") }

function C:OnEffectStart(target, caster)
  if not world.Actor.IsDead(target) then return end
  world.Actor.Resurrect(target)
  world.ActiveMagicEffect.Command(self, target)
  self.raised = target
end

function C:OnEffectFinish(target, caster)
  if self.raised then world.Actor.Kill(self.raised) end
end

return C
