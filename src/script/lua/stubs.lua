-- What a declared native does while no Odin verb does it. open_world runs this over `world` after it
-- installs the verbs (world_*.odin).

-- MANIFEST is the native API that the base scripts of LE and SE declare (tools/pexdump --emit-manifest): class ->
-- native -> its answer with no body. "n" None, "b" false, "i" 0, "f" 0.0, "s" "". A "g" before the
-- tag marks a global (not upper case: this VM's == ignores case). A number is the answer itself, where its
-- type's zero would be wrong.
local MANIFEST = {
  ActiveMagicEffect = {
    AddInventoryEventFilter = "n", Dispel = "n", GetBaseObject = "n", GetCasterActor = "n",
    GetTargetActor = "n", RegisterForAnimationEvent = "b", RegisterForLOS = "n", RegisterForSingleLOSGain = "n",
    RegisterForSingleLOSLost = "n", RegisterForSingleUpdate = "n", RegisterForSingleUpdateGameTime = "n",
    RegisterForSleep = "n", RegisterForTrackedStatsEvent = "n", RegisterForUpdate = "n",
    RegisterForUpdateGameTime = "n", RemoveAllInventoryEventFilters = "n", RemoveInventoryEventFilter = "n",
    StartObjectProfiling = "n", StopObjectProfiling = "n", UnregisterForAnimationEvent = "n",
    UnregisterForLOS = "n", UnregisterForSleep = "n", UnregisterForTrackedStatsEvent = "n",
    UnregisterForUpdate = "n", UnregisterForUpdateGameTime = "n",
  },
  Actor = {
    AddPerk = "n", AddShout = "b", AddSpell = "b", AllowBleedoutDialogue = "n", AllowPCDialogue = "n",
    AttachAshPile = "n", CanFlyHere = "b", ClearArrested = "n", ClearExpressionOverride = "n",
    ClearExtraArrows = "n", ClearForcedMovement = "n", ClearKeepOffsetFromActor = "n", ClearLookAt = "n",
    DamageActorValue = "n", Dismount = "b", DispelAllSpells = "n", DispelSpell = "b", DoCombatSpellApply = "n",
    DrawWeapon = "n", EnableAI = "n", EndDeferredKill = "n", EquipItem = "n", EquipShout = "n",
    EquipSpell = "n", EvaluatePackage = "n", ForceActorValue = "n", ForceMovementDirection = "n",
    ForceMovementDirectionRamp = "n", ForceMovementRotationSpeed = "n", ForceMovementRotationSpeedRamp = "n",
    ForceMovementSpeed = "n", ForceMovementSpeedRamp = "n", ForceTargetAngle = "n", ForceTargetDirection = "n",
    ForceTargetSpeed = "n", GetActorValue = "f", GetActorValueMax = "f", GetActorValuePercentage = "f",
    GetBaseActorValue = "f", GetBribeAmount = "i", GetCombatState = "i", GetCombatTarget = "n",
    GetCrimeFaction = "n", GetCurrentPackage = "n", GetDialogueTarget = "n", GetEquippedArmorInSlot = "n",
    GetEquippedItemType = "i", GetEquippedShield = "n", GetEquippedShout = "n", GetEquippedSpell = "n",
    GetEquippedWeapon = "n", GetFactionRank = "i", GetFactionReaction = "i", GetFlyingState = "i",
    GetForcedLandingMarker = "n", GetGoldAmount = "i", GetHighestRelationshipRank = "i", GetKiller = "n",
    GetLevel = "i", GetLeveledActorBase = "n", GetLightLevel = 100.0, GetLowestRelationshipRank = "i",
    GetNoBleedoutRecovery = "b", GetPlayerControls = "b", GetRace = "n", GetRelationshipRank = "i",
    GetSitState = "i", GetSleepState = "i", GetVoiceRecoveryTime = "f", GetWarmthRating = "f",
    HasAssociation = "b", HasFamilyRelationship = "b", HasLOS = "b", HasMagicEffect = "b",
    HasMagicEffectWithKeyword = "b", HasParentRelationship = "b", HasPerk = "b", HasSpell = "b",
    IsAlarmed = "b", IsAlerted = "b", IsAllowedToFly = "b", IsArrested = "b", IsArrestingTarget = "b",
    IsBeingRidden = "b", IsBleedingOut = "b", IsBribed = "b", IsChild = "b", IsCommandedActor = "b",
    IsDead = "b", IsDetectedBy = "b", IsDoingFavor = "b", IsEquipped = "b", IsEssential = "b", IsFlying = "b",
    IsGhost = "b", IsGuard = "b", IsHostileToActor = "b", IsInCombat = "b", IsInFaction = "b",
    IsInKillMove = "b", IsIntimidated = "b", IsOnMount = "b", IsOverEncumbered = "b",
    IsPlayersLastRiddenHorse = "b", IsPlayerTeammate = "b", IsRunning = "b", IsSneaking = "b",
    IsSprinting = "b", IsTrespassing = "b", IsUnconscious = "b", IsWeaponDrawn = "b", KeepOffsetFromActor = "n",
    Kill = "n", KillSilent = "n", ModActorValue = "n", ModFactionRank = "n", MoveToPackageLocation = "n",
    OpenInventory = "n", PathToReference = "b", PlayIdle = "b", PlayIdleWithTarget = "b",
    PlaySubGraphAnimation = "n", RemoveFromAllFactions = "n", RemoveFromFaction = "n", RemovePerk = "n",
    RemoveShout = "b", RemoveSpell = "b", ResetHealthAndLimbs = "n", RestoreActorValue = "n", Resurrect = "n",
    SendAssaultAlarm = "n", SendLycanthropyStateChanged = "n", SendTrespassAlarm = "n",
    SendVampirismStateChanged = "n", SetActorValue = "n", SetAlert = "n", SetAllowFlying = "n",
    SetAllowFlyingEx = "n", SetAlpha = "n", SetAttackActorOnSight = "n", SetBribed = "n", SetCrimeFaction = "n",
    SetCriticalStage = "n", SetDoingFavor = "n", SetDontMove = "n", SetExpressionOverride = "n",
    SetEyeTexture = "n", SetFactionRank = "n", SetForcedLandingMarker = "n", SetGhost = "n",
    SetHeadTracking = "n", SetIntimidated = "n", SetLookAt = "n", SetNoBleedoutRecovery = "n",
    SetNotShowOnStealthMeter = "n", SetOutfit = "n", SetPlayerControls = "n", SetPlayerResistingArrest = "n",
    SetPlayerTeammate = "n", SetRace = "n", SetRelationshipRank = "n", SetRestrained = "n",
    SetSubGraphFloatVariable = "n", SetUnconscious = "n", SetVehicle = "n", SetVoiceRecoveryTime = "n",
    ShowBarterMenu = "n", ShowGiftMenu = "i", StartCannibal = "n", StartCombat = "n", StartDeferredKill = "n",
    StartSneaking = "n", StartVampireFeed = "n", StopCombat = "n", StopCombatAlarm = "n", TrapSoul = "b",
    UnequipAll = "n", UnequipItem = "n", UnequipItemSlot = "n", UnequipShout = "n", UnequipSpell = "n",
    UnLockOwnedDoorsInCell = "n", WillIntimidateSucceed = "b", WornHasKeyword = "b",
  },
  ActorBase = {
    GetClass = "n", GetDeadCount = "i", GetGiftFilter = "n", GetRace = "n", GetSex = "i", IsEssential = "b",
    IsInvulnerable = "b", IsProtected = "b", IsUnique = "b", SetEssential = "n", SetInvulnerable = "n",
    SetOutfit = "n", SetProtected = "n",
  },
  Alias = {
    GetOwningQuest = "n", RegisterForAnimationEvent = "b", RegisterForLOS = "n", RegisterForSingleLOSGain = "n",
    RegisterForSingleLOSLost = "n", RegisterForSingleUpdate = "n", RegisterForSingleUpdateGameTime = "n",
    RegisterForSleep = "n", RegisterForTrackedStatsEvent = "n", RegisterForUpdate = "n",
    RegisterForUpdateGameTime = "n", StartObjectProfiling = "n", StopObjectProfiling = "n",
    UnregisterForAnimationEvent = "n", UnregisterForLOS = "n", UnregisterForSleep = "n",
    UnregisterForTrackedStatsEvent = "n", UnregisterForUpdate = "n", UnregisterForUpdateGameTime = "n",
  },
  Armor = {
    GetWarmthRating = "f",
  },
  Cell = {
    GetActorOwner = "n", GetFactionOwner = "n", IsAttached = "b", IsInterior = "b", Reset = "n",
    SetActorOwner = "n", SetFactionOwner = "n", SetFogColor = "n", SetFogPlanes = "n", SetFogPower = "n",
    SetPublic = "n",
  },
  Debug = {
    CenterOnCell = "gn", CenterOnCellAndWait = "gf", CloseUserLog = "gn", DBSendPlayerPosition = "gn",
    DebugChannelNotify = "gn", DumpAliasData = "gn", GetConfigName = "gs", GetPlatformName = "gs",
    GetVersionNumber = "gs", MessageBox = "gn", Notification = "gn", OpenUserLog = "gb",
    PlayerMoveToAndWait = "gf", QuitGame = "gn", SendAnimationEvent = "gn", SetFootIK = "gn", SetGodMode = "gn",
    ShowRefPosition = "gn", StartScriptProfiling = "gn", StartStackProfiling = "gn", StopScriptProfiling = "gn",
    StopStackProfiling = "gn", TakeScreenshot = "gn", ToggleAI = "gn", ToggleCollisions = "gn",
    ToggleMenus = "gn", Trace = "gn", TraceStack = "gn", TraceUser = "gb",
  },
  EffectShader = {
    Play = "n", Stop = "n",
  },
  Enchantment = {
    IsHostile = "b",
  },
  Faction = {
    CanPayCrimeGold = "b", GetCrimeGold = "i", GetCrimeGoldNonViolent = "i", GetCrimeGoldViolent = "i",
    GetInfamy = "i", GetInfamyNonViolent = "i", GetInfamyViolent = "i", GetReaction = "i",
    GetStolenItemValueCrime = "i", GetStolenItemValueNoCrime = "i", IsFactionInCrimeGroup = "b",
    IsPlayerExpelled = "b", ModCrimeGold = "n", ModReaction = "n", PlayerPayCrimeGold = "n",
    SendAssaultAlarm = "n", SendPlayerToJail = "n", SetAlly = "n", SetCrimeGold = "n",
    SetCrimeGoldViolent = "n", SetEnemy = "n", SetPlayerEnemy = "n", SetPlayerExpelled = "n", SetReaction = "n",
  },
  Form = {
    GetFormID = "i", GetGoldValue = "i", HasKeyword = "b", PlayerKnows = "b", RegisterForAnimationEvent = "b",
    RegisterForLOS = "n", RegisterForSingleLOSGain = "n", RegisterForSingleLOSLost = "n",
    RegisterForSingleUpdate = "n", RegisterForSingleUpdateGameTime = "n", RegisterForSleep = "n",
    RegisterForTrackedStatsEvent = "n", RegisterForUpdate = "n", RegisterForUpdateGameTime = "n",
    StartObjectProfiling = "n", StopObjectProfiling = "n", UnregisterForAnimationEvent = "n",
    UnregisterForLOS = "n", UnregisterForSleep = "n", UnregisterForTrackedStatsEvent = "n",
    UnregisterForUpdate = "n", UnregisterForUpdateGameTime = "n",
  },
  FormList = {
    AddForm = "n", Find = "i", GetAt = "n", GetSize = "i", HasForm = "b", RemoveAddedForm = "n", Revert = "n",
  },
  Game = {
    AddAchievement = "gn", AddHavokBallAndSocketConstraint = "gb", AddPerkPoints = "gn", AdvanceSkill = "gn",
    CalculateFavorCost = "gi", ClearPrison = "gn", ClearTempEffects = "gn", DisablePlayerControls = "gn",
    EnableFastTravel = "gn", EnablePlayerControls = "gn", FadeOutGame = "gn", FastTravel = "gn",
    FindClosestActor = "gn", FindClosestReferenceOfAnyTypeInList = "gn", FindClosestReferenceOfType = "gn",
    FindRandomActor = "gn", FindRandomReferenceOfAnyTypeInList = "gn", FindRandomReferenceOfType = "gn",
    ForceFirstPerson = "gn", ForceThirdPerson = "gn", GetForm = "gn", GetFormFromFile = "gn",
    GetGameSettingFloat = "gf", GetGameSettingInt = "gi", GetGameSettingString = "gs", GetPlayer = "gn",
    GetPlayerGrabbedRef = "gn", GetPlayersLastRiddenHorse = "gn", GetRealHoursPassed = "gf",
    GetSunPositionX = "gf", GetSunPositionY = "gf", GetSunPositionZ = "gf", HideTitleSequenceMenu = "gn",
    IncrementSkill = "gn", IncrementSkillBy = "gn", IncrementStat = "gn", IsActivateControlsEnabled = "gb",
    IsCamSwitchControlsEnabled = "gb", IsFastTravelControlsEnabled = "gb", IsFastTravelEnabled = "gb",
    IsFightingControlsEnabled = "gb", IsJournalControlsEnabled = "gb", IsLookingControlsEnabled = "gb",
    IsMenuControlsEnabled = "gb", IsMovementControlsEnabled = "gb", IsPlayerSungazing = "gb",
    IsSneakingControlsEnabled = "gb", IsWordUnlocked = "gb", PlayBink = "gn", PrecacheCharGen = "gn",
    PrecacheCharGenClear = "gn", QueryStat = "gi", QuitToMainMenu = "gn", RemoveHavokConstraints = "gb",
    RequestAutoSave = "gn", RequestModel = "gn", RequestSave = "gn", SendWereWolfTransformation = "gn",
    ServeTime = "gn", SetAllowFlyingMountLandingRequests = "gn", SetBeastForm = "gn", SetCameraTarget = "gn",
    SetHudCartMode = "gn", SetInChargen = "gn", SetPlayerAIDriven = "gn", SetPlayerReportCrime = "gn",
    SetSittingRotation = "gn", SetSunGazeImageSpaceModifier = "gn", ShakeCamera = "gn", ShakeController = "gn",
    ShowFirstPersonGeometry = "gn", ShowLimitedRaceMenu = "gn", ShowRaceMenu = "gn",
    ShowTitleSequenceMenu = "gn", ShowTrainingMenu = "gn", StartTitleSequence = "gn", TeachWord = "gn",
    TriggerScreenBlood = "gn", UnlockWord = "gn", UsingGamepad = "gb",
  },
  GlobalVariable = {
    GetValue = "f", SetValue = "n",
  },
  ImageSpaceModifier = {
    Apply = "n", ApplyCrossFade = "n", PopTo = "n", Remove = "n", RemoveCrossFade = "gn",
  },
  Ingredient = {
    IsHostile = "b", LearnAllEffects = "n", LearnEffect = "n", LearnNextEffect = "i",
  },
  Keyword = {
    SendStoryEvent = "n", SendStoryEventAndWait = "b",
  },
  LeveledActor = {
    AddForm = "n", Revert = "n",
  },
  LeveledItem = {
    AddForm = "n", Revert = "n",
  },
  LeveledSpell = {
    AddForm = "n", Revert = "n",
  },
  Light = {
    GetWarmthRating = "f",
  },
  Location = {
    GetKeywordData = "f", GetRefTypeAliveCount = "i", GetRefTypeDeadCount = "i", HasCommonParent = "b",
    HasRefType = "b", IsChild = "b", IsCleared = "b", IsLoaded = "b", SetCleared = "n", SetKeywordData = "n",
  },
  LocationAlias = {
    Clear = "n", ForceLocationTo = "n", GetLocation = "n",
  },
  MagicEffect = {
    GetAssociatedSkill = "s",
  },
  Math = {
    abs = "gf", acos = "gf", asin = "gf", atan = "gf", Ceiling = "gi", cos = "gf", DegreesToRadians = "gf",
    Floor = "gi", pow = "gf", RadiansToDegrees = "gf", sin = "gf", sqrt = "gf", tan = "gf",
  },
  Message = {
    ResetHelpMessage = "gn", Show = "i", ShowAsHelpMessage = "n",
  },
  MusicType = {
    Add = "n", Remove = "n",
  },
  ObjectReference = {
    Activate = "b", AddDependentAnimatedObjectReference = "b", AddInventoryEventFilter = "n", AddItem = "n",
    AddToMap = "n", ApplyHavokImpulse = "n", BlockActivation = "n", CalculateEncounterLevel = "i",
    CanFastTravelToMarker = "b", ClearDestruction = "n", CreateDetectionEvent = "n", DamageObject = "n",
    Delete = "n", Disable = "n", DisableNoWait = "n", DropObject = "n", Enable = "n", EnableFastTravel = "n",
    EnableNoWait = "n", ForceAddRagdollToWorld = "n", ForceRemoveRagdollFromWorld = "n", GetActorOwner = "n",
    GetAllItemsCount = "i", GetAngleX = "f", GetAngleY = "f", GetAngleZ = "f", GetAnimationVariableBool = "b",
    GetAnimationVariableFloat = "f", GetAnimationVariableInt = "i", GetBaseObject = "n",
    GetCurrentDestructionStage = "i", GetCurrentLocation = "n", GetCurrentScene = "n", GetDistance = "f",
    GetEditorLocation = "n", GetFactionOwner = "n", GetHeadingAngle = "f", GetHeight = "f", GetItemCount = "i",
    GetItemHealthPercent = "f", GetKey = "n", GetLength = "f", GetLinkedRef = "n", GetLockLevel = "i",
    GetMass = "f", GetNthLinkedRef = "n", GetOpenState = "i", GetParentCell = "n", GetPositionX = "f",
    GetPositionY = "f", GetPositionZ = "f", GetScale = "f", GetTriggerObjectCount = "i", GetVoiceType = "n",
    GetWidth = "f", GetWorldSpace = "n", HasEffectKeyword = "b", HasNode = "b", HasRefType = "b",
    IgnoreFriendlyHits = "n", InterruptCast = "n", Is3DLoaded = "b", IsActivateChild = "b",
    IsActivationBlocked = "b", IsContainerEmpty = "b", IsDeleted = "b", IsDisabled = "b",
    IsFurnitureInUse = "b", IsFurnitureMarkerInUse = "b", IsIgnoringFriendlyHits = "b",
    IsInDialogueWithPlayer = "b", IsLockBroken = "b", IsLocked = "b", IsMapMarkerVisible = "b",
    KnockAreaEffect = "n", Lock = "n", MoveTo = "n", MoveToInteractionLocation = "n",
    MoveToMyEditorLocation = "n", MoveToNode = "n", PlaceActorAtMe = "n", PlaceAtMe = "n", PlayAnimation = "b",
    PlayAnimationAndWait = "b", PlayGamebryoAnimation = "b", PlayImpactEffect = "b",
    PlaySyncedAnimationAndWaitSS = "b", PlaySyncedAnimationSS = "b", PlayTerrainEffect = "n",
    ProcessTrapHit = "n", PushActorAway = "n", RemoveAllInventoryEventFilters = "n", RemoveAllItems = "n",
    RemoveAllStolenItems = "n", RemoveDependentAnimatedObjectReference = "b", RemoveInventoryEventFilter = "n",
    RemoveItem = "n", Reset = "n", Say = "n", SendStealAlarm = "n", SetActorCause = "n", SetActorOwner = "n",
    SetAngle = "n", SetAnimationVariableBool = "n", SetAnimationVariableFloat = "n",
    SetAnimationVariableInt = "n", SetContainerAllowStolenItems = "n", SetDestroyed = "n",
    SetFactionOwner = "n", SetLockLevel = "n", SetMotionType = "n", SetNoFavorAllowed = "n", SetOpen = "n",
    SetPosition = "n", SetScale = "n", SplineTranslateTo = "n", SplineTranslateToRefNode = "n",
    StopTranslation = "n", TetherToHorse = "n", TranslateTo = "n", WaitForAnimationEvent = "b",
  },
  Package = {
    GetOwningQuest = "n", GetTemplate = "n",
  },
  Potion = {
    IsHostile = "b",
  },
  Quest = {
    CompleteAllObjectives = "n", CompleteQuest = "n", FailAllObjectives = "n", GetAlias = "n",
    GetCurrentStageID = "i", IsActive = "b", IsCompleted = "b", IsObjectiveCompleted = "b",
    IsObjectiveDisplayed = "b", IsObjectiveFailed = "b", IsRunning = "b", IsStageDone = "b", IsStarting = "b",
    IsStopped = "b", IsStopping = "b", Reset = "n", SetActive = "n", SetCurrentStageID = "b",
    SetObjectiveCompleted = "n", SetObjectiveDisplayed = "n", SetObjectiveFailed = "n", Start = "b", Stop = "n",
    UpdateCurrentInstanceGlobal = "b",
  },
  ReferenceAlias = {
    AddInventoryEventFilter = "n", Clear = "n", ForceRefTo = "n", GetReference = "n",
    RemoveAllInventoryEventFilters = "n", RemoveInventoryEventFilter = "n",
  },
  Scene = {
    ForceStart = "n", GetOwningQuest = "n", IsActionComplete = "b", IsPlaying = "b", Start = "n", Stop = "n",
  },
  Scroll = {
    Cast = "n",
  },
  ShaderParticleGeometry = {
    Apply = "n", Remove = "n",
  },
  Sound = {
    Play = "i", PlayAndWait = "b", SetInstanceVolume = "gn", StopInstance = "gn",
  },
  SoundCategory = {
    Mute = "n", Pause = "n", SetFrequency = "n", SetVolume = "n", UnMute = "n", UnPause = "n",
  },
  Spell = {
    Cast = "n", IsHostile = "b", Preload = "n", RemoteCast = "n", Unload = "n",
  },
  Topic = {
    Add = "n",
  },
  TopicInfo = {
    GetOwningQuest = "n",
  },
  Utility = {
    CaptureFrameRate = "gs", EndFrameRateCapture = "gn", GameTimeToString = "gs", GetAverageFrameRate = "gf",
    GetBudgetCount = "gi", GetBudgetName = "gs", GetCurrentBudget = "gi", GetCurrentGameTime = "gf",
    GetCurrentMemory = "gi", GetCurrentRealTime = "gf", GetMaxFrameRate = "gf", GetMinFrameRate = "gf",
    IsInMenuMode = "gb", OverBudget = "gb", RandomFloat = "gf", RandomInt = "gi", SetINIBool = "gn",
    SetINIFloat = "gn", SetINIInt = "gn", SetINIString = "gn", StartFrameRateCapture = "gn", Wait = "gn",
    WaitGameTime = "gn", WaitMenuMode = "gn",
  },
  VisualEffect = {
    Play = "n", Stop = "n",
  },
  Weapon = {
    Fire = "n",
  },
  Weather = {
    FindWeather = "gn", ForceActive = "n", GetClassification = "i", GetCurrentWeather = "gn",
    GetCurrentWeatherTransition = "gf", GetOutgoingWeather = "gn", GetSkyMode = "gi", ReleaseOverride = "gn",
    SetActive = "n",
  },
  ScriptObject = {}, -- declares no native, but is an engine class
}

local ZERO = { b = false, i = 0, f = 0.0, s = "" }

local function low(name) return type(name) == "string" and name:lower() or "" end

local function answer_of(ret)
  if type(ret) == "number" then return ret end
  return ZERO[ret:sub(-1)]
end

local function to_num(v) return type(v) == "boolean" and (v and 1 or 0) or v end

-- A condition function can answer for a method that returns a bool or a number. Its own answer may be a float
-- where the native gives a bool, and 0 is true in Lua.
local FROM_CONDITION = {
  b = function(v) return v ~= false and v ~= 0 end,
  i = function(v) local n = to_num(v); return math.tointeger(n) or math.floor(n) end,
  f = function(v) return to_num(v) + 0.0 end,
}

-- fold_case makes `t` answer its keys in any case, through `names` (lower case -> key). It caches each
-- spelling, so only the first use of one misses.
local function fold_case(t, names)
  setmetatable(t, { __index = function(_, k)
    local name = names[low(k)]
    if name == nil then return nil end
    local v = rawget(t, name)
    rawset(t, k, v)
    return v
  end })
end

local function names_of(t, of_type)
  local names = {}
  for k, v in pairs(t) do
    if type(v) == of_type then names[low(k)] = k end
  end
  return names
end

-- warn_once(key, message) logs a stub's first call. condition_fn(self, fn, ...) runs the condition
-- function `fn`, and has_condition_fn(fn) says whether there is one.
return function(world, warn_once, condition_fn, has_condition_fn)
  local kinds = {} -- installed function -> "stub" or "condition"; any other is an Odin verb
  local engine, declared = {}, {} -- lower-case "class" and "class.fn"

  local function stub(name, val)
    local message = "unimplemented native " .. name .. " -> " .. tostring(val)
    return function()
      warn_once(name, message)
      return val
    end
  end

  local function stand_in(fn, convert)
    return function(self, ...) return convert(condition_fn(self, fn, ...)) end
  end

  for class, natives in pairs(MANIFEST) do
    engine[low(class)] = true
    world[class] = world[class] or {}
    local verbs = world[class]
    local names = names_of(verbs, "function")
    for fn, ret in pairs(natives) do
      declared[low(class .. "." .. fn)] = true
      if not names[low(fn)] then
        local convert = FROM_CONDITION[ret]
        local condition = convert and has_condition_fn(fn)
        local f = condition and stand_in(fn, convert) or stub(class .. "." .. fn, answer_of(ret))
        kinds[f] = condition and "condition" or "stub"
        verbs[fn], names[low(fn)] = f, fn
      end
    end
    fold_case(verbs, names)
  end
  for _, verbs in pairs(world) do -- our own classes
    if type(verbs) == "table" and not getmetatable(verbs) then fold_case(verbs, names_of(verbs, "function")) end
  end
  local classes = names_of(world, "table")
  fold_case(world, classes)

  local function find(class, fn)
    local name = classes[low(class)]
    local f = name and world[name][fn]
    if f then return name, f, kinds[f] or "impl" end
  end

  local function is_kind(class, fn, want)
    local _, _, kind = find(class, fn)
    return kind == want
  end

  world._manifest = MANIFEST
  function world._is_engine_class(name) return engine[low(name)] == true end
  function world._is_declared(class, fn) return declared[low(class) .. "." .. low(fn)] == true end
  function world._is_implemented(class, fn) return is_kind(class, fn, "impl") end
  function world._is_condition(class, fn) return is_kind(class, fn, "condition") end

  -- _resolve_class_fn(chain, fn) is the first class of `chain` (a list or one class name) that has `fn`,
  -- the function, and its kind: "impl", "condition" or "stub". Nothing when no class has it.
  function world._resolve_class_fn(chain, fn)
    if type(chain) == "string" then return find(chain, fn) end
    for _, class in ipairs(chain) do
      local name, f, kind = find(class, fn)
      if name then return name, f, kind end
    end
  end
end
