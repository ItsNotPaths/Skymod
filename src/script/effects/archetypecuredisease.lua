-- The Cure Disease archetype: every disease on the target ends.
local rt = require('skymod.rt')
local world = require('skymod.world')
local C = rt.class("ArchetypeCureDisease", nil)

function C:OnEffectStart(target, caster) world.Actor.DispelTagged(target, "disease") end

return C
