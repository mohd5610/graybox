#include "GBCharacter.h"
#include "GBUtil.h"
#include "GBGrenade.h"
#include "GBGameMode.h"
#include "GBGore.h"
#include "GBPerson.h"
#include "Camera/CameraComponent.h"
#include "Components/CapsuleComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Components/PointLightComponent.h"
#include "GameFramework/CharacterMovementComponent.h"
#include "GameFramework/PlayerController.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "Engine/World.h"

namespace
{
	const float WALK_SPEED = 520.f;
	const float SPRINT_SPEED = 800.f;
	const float JUMP_Z = 540.f;
	const float MOUSE_SENS_DEG = 0.126f;   // 0.0022 rad per pixel
	const float RIFLE_FIRE_RATE = 0.105f;
	const float RIFLE_RELOAD = 1.5f;
	const float RIFLE_DAMAGE = 30.f;
	const float SHOTGUN_PELLETS = 9;
	const float SHOTGUN_DAMAGE = 14.f;
	const float SHOTGUN_SPREAD = 3.5f;
	const float SHOTGUN_PUMP = 0.82f;
	const float SHOTGUN_RELOAD = 2.4f;
	const float SHOTGUN_IMPULSE = 0.6f;
	const float GRENADE_CD = 1.1f;
	const float GRENADE_THROW = 1300.f;
	const float RANGE_CM = 25000.f;
	const FVector GUN_BASE(46.f, 17.f, -19.f);
	const FVector GUN_ADS(30.f, 0.f, -11.f);
}

AGrayboxCharacter::AGrayboxCharacter()
{
	PrimaryActorTick.bCanEverTick = true;

	GetCapsuleComponent()->InitCapsuleSize(34.f, 90.f);

	Cam = CreateDefaultSubobject<UCameraComponent>(TEXT("Cam"));
	Cam->SetupAttachment(GetCapsuleComponent());
	Cam->SetRelativeLocation(FVector(0.f, 0.f, 72.f));
	Cam->bUsePawnControlRotation = true;
	Cam->SetFieldOfView(82.f);

	GunRoot = CreateDefaultSubobject<USceneComponent>(TEXT("GunRoot"));
	GunRoot->SetupAttachment(Cam);

	bUseControllerRotationYaw = true;
	bUseControllerRotationPitch = false;

	UCharacterMovementComponent* Move = GetCharacterMovement();
	Move->MaxWalkSpeed = WALK_SPEED;
	Move->JumpZVelocity = JUMP_Z;
	Move->GravityScale = 1.94f;
	Move->AirControl = 0.35f;
	Move->BrakingDecelerationWalking = 2400.f;
	Move->MaxAcceleration = 3000.f;
	Move->GroundFriction = 8.f;
	Move->bOrientRotationToMovement = false;
	Move->bCanWalkOffLedges = true;
	Move->SetWalkableFloorAngle(46.f);
	Move->MaxStepHeight = 45.f;
}

FString AGrayboxCharacter::WeaponName(int32 Index)
{
	switch (Index)
	{
	case 0: return TEXT("AKM RIFLE");
	case 1: return TEXT("PUMP SHOTGUN");
	default: return TEXT("FRAG GRENADE");
	}
}

void AGrayboxCharacter::BeginPlay()
{
	Super::BeginPlay();

	UCharacterMovementComponent* Move = GetCharacterMovement();
	Move->MaxWalkSpeed = WALK_SPEED;

	BuildViewModels();
	Weapon = -1;
	SelectWeapon(0);
	SwitchT = 0.f;

	if (APlayerController* PC = Cast<APlayerController>(GetController()))
	{
		PC->SetInputMode(FInputModeGameOnly());
		PC->bShowMouseCursor = false;
	}
}

void AGrayboxCharacter::BuildViewModels()
{
	auto MakePart = [this](int32 W, UStaticMesh* Mesh, const FVector& Loc, const FRotator& Rot, const FVector& Scale, const FLinearColor& Col) -> UStaticMeshComponent*
	{
		UMaterialInstanceDynamic* M = GB::ColorMat(this, Col, 0.5f);
		UStaticMeshComponent* C = GB::AddMesh(this, GunRoot, Mesh, Loc, Rot, Scale, M, false, true);
		C->SetCastShadow(false);
		ViewComps.Add(C);
		WeaponComps[W].Add(C);
		return C;
	};

	const FLinearColor Metal(0.10f, 0.10f, 0.11f);
	const FLinearColor Steel(0.18f, 0.18f, 0.20f);
	const FLinearColor Wood(0.33f, 0.20f, 0.11f);
	const FRotator BarrelRot(90.f, 0.f, 0.f);

	// --- AKM (weapon 0): local +X is forward
	MakePart(0, GB::CubeMesh(), FVector(0.f, 0.f, 0.f), FRotator::ZeroRotator, FVector(0.30f, 0.045f, 0.062f), Metal);
	MakePart(0, GB::CubeMesh(), FVector(-25.f, 0.f, -1.f), FRotator::ZeroRotator, FVector(0.24f, 0.036f, 0.052f), Wood);
	MakePart(0, GB::CubeMesh(), FVector(22.f, 0.f, -0.5f), FRotator::ZeroRotator, FVector(0.16f, 0.038f, 0.044f), Wood);
	MakePart(0, GB::CubeMesh(), FVector(40.f, 0.f, 0.5f), FRotator::ZeroRotator, FVector(0.10f, 0.03f, 0.03f), Steel);
	MakePart(0, GB::CylinderMesh(), FVector(46.f, 0.f, 0.8f), BarrelRot, FVector(0.022f, 0.022f, 0.62f), Steel);
	MakePart(0, GB::CubeMesh(), FVector(6.f, 0.f, -9.5f), FRotator(0.f, 0.f, 14.f), FVector(0.05f, 0.028f, 0.13f), Metal);
	MakePart(0, GB::CubeMesh(), FVector(-8.f, 0.f, -7.5f), FRotator(0.f, 0.f, -10.f), FVector(0.045f, 0.03f, 0.095f), Wood);
	MakePart(0, GB::CubeMesh(), FVector(46.f, 0.f, 4.2f), FRotator::ZeroRotator, FVector(0.022f, 0.008f, 0.038f), Steel);
	MakePart(0, GB::CubeMesh(), FVector(24.f, 0.f, 4.6f), FRotator::ZeroRotator, FVector(0.035f, 0.01f, 0.03f), Steel);

	// --- Pump shotgun (weapon 1)
	MakePart(1, GB::CubeMesh(), FVector(0.f, 0.f, 0.f), FRotator::ZeroRotator, FVector(0.28f, 0.045f, 0.062f), Steel);
	MakePart(1, GB::CubeMesh(), FVector(-23.f, 0.f, -1.f), FRotator::ZeroRotator, FVector(0.24f, 0.036f, 0.05f), Wood);
	MakePart(1, GB::CylinderMesh(), FVector(43.f, 0.f, 1.2f), BarrelRot, FVector(0.03f, 0.03f, 0.72f), Metal);
	MakePart(1, GB::CylinderMesh(), FVector(30.f, 0.f, -3.2f), BarrelRot, FVector(0.022f, 0.022f, 0.60f), Metal);
	MakePart(1, GB::CubeMesh(), FVector(25.f, 0.f, -4.f), FRotator::ZeroRotator, FVector(0.15f, 0.042f, 0.045f), Wood);
	MakePart(1, GB::CubeMesh(), FVector(-8.f, 0.f, -7.5f), FRotator(0.f, 0.f, -10.f), FVector(0.045f, 0.03f, 0.09f), Wood);

	// --- held grenade (weapon 2), attached to the camera directly
	HeldGrenade = GB::AddMesh(this, Cam, GB::SphereMesh(), FVector(24.f, 15.f, -20.f), FRotator::ZeroRotator, FVector(0.085f), GB::ColorMat(this, FLinearColor(0.18f, 0.22f, 0.16f), 0.6f), false, true);
	HeldGrenade->SetCastShadow(false);
	ViewComps.Add(HeldGrenade);

	// muzzle flash + light
	MuzzleFlash = GB::AddMesh(this, GunRoot, GB::SphereMesh(), FVector(54.f, 0.f, 0.8f), FRotator::ZeroRotator, FVector(0.13f), GB::ColorMat(this, FLinearColor(1.f, 0.75f, 0.25f), 0.2f), false, true);
	MuzzleFlash->SetCastShadow(false);
	MuzzleFlash->SetVisibility(false);
	ViewComps.Add(MuzzleFlash);

	MuzzleLight = NewObject<UPointLightComponent>(this);
	MuzzleLight->SetMobility(EComponentMobility::Movable);
	MuzzleLight->SetupAttachment(GunRoot);
	MuzzleLight->RegisterComponent();
	AddInstanceComponent(MuzzleLight);
	MuzzleLight->SetRelativeLocation(FVector(56.f, 0.f, 2.f));
	MuzzleLight->SetLightColor(FLinearColor(1.f, 0.65f, 0.3f));
	MuzzleLight->SetIntensity(0.f);
	MuzzleLight->SetAttenuationRadius(600.f);
	MuzzleLight->SetCastShadows(false);
}

void AGrayboxCharacter::SelectWeapon(int32 Index)
{
	if (Index < 0 || Index > 2) return;
	if (Index == Weapon) return;
	Weapon = Index;
	SwitchT = 0.28f;
	bReloading = false;
	ReloadT = 0.f;
	HeldHideT = 0.f;
	for (int32 W = 0; W < 3; ++W)
	{
		for (UStaticMeshComponent* C : WeaponComps[W])
		{
			if (C) C->SetVisibility(W == Weapon);
		}
	}
	if (HeldGrenade) HeldGrenade->SetVisibility(Weapon == 2);
}

void AGrayboxCharacter::StartReload()
{
	if (Weapon > 1 || bReloading) return;
	if (Ammo[Weapon] >= MagSize[Weapon]) return;
	bReloading = true;
	ReloadDur = (Weapon == 0) ? RIFLE_RELOAD : SHOTGUN_RELOAD;
	ReloadT = ReloadDur;
}

FVector AGrayboxCharacter::GetViewModelMuzzleWorld() const
{
	if (GunRoot && Cam)
	{
		return GunRoot->GetComponentTransform().TransformPosition(FVector(55.f, 0.f, 0.8f));
	}
	return GetActorLocation();
}

bool AGrayboxCharacter::TraceShot(const FVector& Dir, float Damage, float Impulse)
{
	const FVector Start = Cam ? Cam->GetComponentLocation() : GetActorLocation();
	const FVector End = Start + Dir.GetSafeNormal() * RANGE_CM;
	FHitResult Hit;
	FCollisionQueryParams Params(SCENE_QUERY_STAT(GBShot), false, this);
	Params.AddIgnoredActor(this);
	const bool bHit = GetWorld()->LineTraceSingleByChannel(Hit, Start, End, ECC_Visibility, Params);
	AGrayboxGameMode* GM = Cast<AGrayboxGameMode>(GetWorld()->GetAuthGameMode());

	bool bHitPerson = false;
	if (bHit)
	{
		AGrayboxPerson* Person = Cast<AGrayboxPerson>(Hit.GetActor());
		if (Person)
		{
			const int32 Part = Person->PartFromComponent(Hit.GetComponent());
			if (Part >= 0)
			{
				const bool bWasDead = Person->IsDead();
				Person->TakeHit(Part, Hit.ImpactPoint, Dir, Damage, Impulse);
				bHitPerson = true;
				if (GM) GM->NotifyShotHit(!bWasDead && Person->IsDead());
			}
		}
		else
		{
			if (GM && GM->GetGore()) GM->GetGore()->WallHit(Hit.ImpactPoint, Hit.ImpactNormal);
		}
	}
	if (GM) GM->ReportShot(Start, bHit ? Hit.ImpactPoint : End);
	return bHitPerson;
}

void AGrayboxCharacter::FireRifle()
{
	APlayerController* PC = Cast<APlayerController>(GetController());
	if (!PC) return;
	if (Ammo[0] <= 0)
	{
		StartReload();
		return;
	}
	Ammo[0]--;
	FireCD = RIFLE_FIRE_RATE;
	FlashT = 0.045f;
	Kick = 1.f;
	Spread = FMath::Min(Spread + 0.32f, 2.4f);

	const FRotator CamRot = PC->GetControlRotation();
	const float AdsScale = FMath::Lerp(1.f, 0.55f, AdsAlpha);
	const float S = FMath::DegreesToRadians(0.25f + Spread) * AdsScale;
	FRotator DirRot = CamRot;
	DirRot.Pitch += FMath::FRandRange(-S, S) * 57.3f;
	DirRot.Yaw += FMath::FRandRange(-S, S) * 57.3f;
	TraceShot(DirRot.Vector(), RIFLE_DAMAGE, 1.f);

	// recoil: the muzzle climbs a little with every round
	FRotator R = PC->GetControlRotation();
	R.Pitch = FMath::Clamp(R.Pitch + FMath::FRandRange(0.45f, 0.85f), -85.f, 85.f);
	R.Yaw += FMath::FRandRange(-0.2f, 0.2f);
	PC->SetControlRotation(R);
}

void AGrayboxCharacter::FireShotgun()
{
	APlayerController* PC = Cast<APlayerController>(GetController());
	if (!PC) return;
	if (Ammo[1] <= 0)
	{
		StartReload();
		return;
	}
	Ammo[1]--;
	FireCD = SHOTGUN_PUMP;
	FlashT = 0.06f;
	Kick = 1.f;
	const float AdsScale = FMath::Lerp(1.f, 0.7f, AdsAlpha);
	const FRotator CamRot = PC->GetControlRotation();
	const float Cone = FMath::DegreesToRadians(SHOTGUN_SPREAD * AdsScale);
	bool bAny = false;
	for (int32 i = 0; i < (int32)SHOTGUN_PELLETS; ++i)
	{
		const float A = FMath::FRandRange(0.f, 2.f * PI);
		const float R = FMath::Sqrt(FMath::FRand()) * Cone;
		FRotator D = CamRot;
		D.Yaw += FMath::Cos(A) * R * 57.3f;
		D.Pitch += FMath::Sin(A) * R * 57.3f;
		if (TraceShot(D.Vector(), SHOTGUN_DAMAGE, SHOTGUN_IMPULSE)) bAny = true;
	}
	FRotator R = PC->GetControlRotation();
	R.Pitch = FMath::Clamp(R.Pitch + FMath::FRandRange(2.0f, 3.0f), -85.f, 85.f);
	PC->SetControlRotation(R);
}

void AGrayboxCharacter::ThrowGrenade()
{
	if (GrenadeCd > 0.f) return;
	GrenadeCd = GRENADE_CD;
	APlayerController* PC = Cast<APlayerController>(GetController());
	const FVector CamLoc = Cam ? Cam->GetComponentLocation() : GetActorLocation();
	const FVector CamDir = PC ? PC->GetControlRotation().Vector() : GetActorForwardVector();
	const FRotator CamRot = PC ? PC->GetControlRotation() : GetActorRotation();
	const FVector Right = FRotationMatrix(CamRot).GetScaledAxis(EAxis::Y);
	FVector Pos = CamLoc + CamDir * 45.f + Right * 15.f - FVector(0, 0, 8.f);
	FVector Vel = CamDir * GRENADE_THROW + FVector(0, 0, 240.f) + GetVelocity();
	FActorSpawnParameters Params;
	Params.SpawnCollisionHandlingOverride = ESpawnActorCollisionHandlingMethod::AlwaysSpawn;
	if (AGrayboxGrenade* G = GetWorld()->SpawnActor<AGrayboxGrenade>(AGrayboxGrenade::StaticClass(), Pos, FRotator::ZeroRotator, Params))
	{
		G->Init(Pos, Vel);
	}
	HeldHideT = 0.6f;
	if (HeldGrenade) HeldGrenade->SetVisibility(false);
	Kick = 0.6f;
}

void AGrayboxCharacter::TryFire()
{
	if (bReloading || FireCD > 0.f || SwitchT > 0.05f) return;
	if (Weapon == 2)
	{
		ThrowGrenade();
		return;
	}
	if (Weapon == 1)
	{
		FireShotgun();
		return;
	}
	FireRifle();
}

void AGrayboxCharacter::HandleInput(float Dt)
{
	APlayerController* PC = Cast<APlayerController>(GetController());
	if (!PC) return;
	AGrayboxGameMode* GM = Cast<AGrayboxGameMode>(GetWorld()->GetAuthGameMode());

	// mouse capture / release
	if (bMenuMouse)
	{
		if (PC->IsInputKeyDown(EKeys::LeftMouseButton))
		{
			bMenuMouse = false;
			PC->SetInputMode(FInputModeGameOnly());
			PC->bShowMouseCursor = false;
			return;
		}
	}
	else
	{
		float DX = 0.f, DY = 0.f;
		PC->GetInputMouseDelta(DX, DY);
		if (DX != 0.f || DY != 0.f)
		{
			FRotator R = PC->GetControlRotation();
			R.Yaw += DX * MOUSE_SENS_DEG;
			R.Pitch = FMath::Clamp(R.Pitch + DY * MOUSE_SENS_DEG, -85.f, 85.f);
			PC->SetControlRotation(R);
		}
	}

	if (PC->WasInputKeyJustPressed(EKeys::Escape))
	{
		bMenuMouse = true;
		PC->SetInputMode(FInputModeGameAndUI());
		PC->bShowMouseCursor = true;
		return;
	}

	if (PC->WasInputKeyJustPressed(EKeys::One)) SelectWeapon(0);
	if (PC->WasInputKeyJustPressed(EKeys::Two)) SelectWeapon(1);
	if (PC->WasInputKeyJustPressed(EKeys::Three)) SelectWeapon(2);
	if (PC->WasInputKeyJustPressed(EKeys::R)) StartReload();

	if (PC->WasInputKeyJustPressed(EKeys::V))
	{
		bFlying = !bFlying;
		if (bFlying)
		{
			GetCharacterMovement()->SetMovementMode(MOVE_Flying);
		}
		else
		{
			GetCharacterMovement()->SetMovementMode(MOVE_Falling);
		}
	}

	if (bFlying)
	{
		if (PC->WasInputKeyJustPressed(EKeys::MouseScrollUp)) FlySpeed = FMath::Min(FlySpeed * 1.2f, 4000.f);
		if (PC->WasInputKeyJustPressed(EKeys::MouseScrollDown)) FlySpeed = FMath::Max(FlySpeed / 1.2f, 200.f);
	}

	if (bMenuMouse) return;

	// weapons
	bADS = PC->IsInputKeyDown(EKeys::RightMouseButton) && Weapon != 2;
	if (PC->IsInputKeyDown(EKeys::LeftMouseButton)) TryFire();

	// sandbox keys (from the Godot HUD)
	if (PC->WasInputKeyJustPressed(EKeys::G) && GM)
	{
		GM->SpawnPersonInFront(this);
	}
	if (PC->WasInputKeyJustPressed(EKeys::X) && GM)
	{
		GM->ClearPeople();
		GM->AddFeed(TEXT("CLEARED"));
	}
	if (PC->WasInputKeyJustPressed(EKeys::C) && GM && GM->GetGore())
	{
		GM->GetGore()->ClearAll();
		GM->AddFeed(TEXT("CLEANED UP"));
	}
	if (PC->WasInputKeyJustPressed(EKeys::T) && GM)
	{
		bAIOn = !bAIOn;
		for (TWeakObjectPtr<AGrayboxPerson>& P : GM->People)
		{
			if (P.IsValid()) P->SetAI(bAIOn);
		}
		GM->AddFeed(bAIOn ? TEXT("PEOPLE ACTIVE") : TEXT("PEOPLE FROZEN"));
	}
	if (PC->WasInputKeyJustPressed(EKeys::B) && GM)
	{
		GM->GoreLevel = (GM->GoreLevel + 1) % 3;
		static const TCHAR* Names[3] = { TEXT("LOW"), TEXT("NORMAL"), TEXT("EXTREME") };
		GM->AddFeed(TEXT("GORE LEVEL"), Names[GM->GoreLevel]);
	}
}

void AGrayboxCharacter::UpdateMovement(float Dt)
{
	APlayerController* PC = Cast<APlayerController>(GetController());
	if (!PC) return;
	const FRotator Ctrl = PC->GetControlRotation();
	const FRotator YawOnly(0.f, Ctrl.Yaw, 0.f);
	const FVector Fwd = YawOnly.Vector();
	const FVector Right = FRotationMatrix(YawOnly).GetScaledAxis(EAxis::Y);

	float AX = 0.f, AY = 0.f;
	if (PC->IsInputKeyDown(EKeys::W)) AX += 1.f;
	if (PC->IsInputKeyDown(EKeys::S)) AX -= 1.f;
	if (PC->IsInputKeyDown(EKeys::D)) AY += 1.f;
	if (PC->IsInputKeyDown(EKeys::A)) AY -= 1.f;

	UCharacterMovementComponent* Move = GetCharacterMovement();

	if (bFlying)
	{
		Move->SetMovementMode(MOVE_Flying);
		const float Speed = FlySpeed * (PC->IsInputKeyDown(EKeys::LeftShift) ? 2.4f : 1.f);
		const FVector Fwd3D = Ctrl.Vector();
		AddMovementInput(Fwd3D, AX);
		AddMovementInput(Right, AY);
		if (PC->IsInputKeyDown(EKeys::SpaceBar)) AddMovementInput(FVector::UpVector, 1.f);
		if (PC->IsInputKeyDown(EKeys::LeftControl)) AddMovementInput(FVector::UpVector, -1.f);
		Move->MaxFlySpeed = Speed;
		Move->MaxAcceleration = Speed * 8.f;
		// keep the spectator camera inside the arena bounds
		FVector P = GetActorLocation();
		P.X = FMath::Clamp(P.X, -2140.f, 2140.f);
		P.Y = FMath::Clamp(P.Y, -2140.f, 2140.f);
		P.Z = FMath::Clamp(P.Z, 30.f, 950.f);
		if (!P.Equals(GetActorLocation())) SetActorLocation(P, false, nullptr, ETeleportType::TeleportPhysics);
		return;
	}

	Move->MaxWalkSpeed = PC->IsInputKeyDown(EKeys::LeftShift) ? SPRINT_SPEED : WALK_SPEED;
	AddMovementInput(Fwd, AX);
	AddMovementInput(Right, AY);
	if (PC->IsInputKeyDown(EKeys::SpaceBar))
	{
		bPressedJump = true;
	}
}

void AGrayboxCharacter::UpdateView(float Dt)
{
	if (!GunRoot) return;

	// ADS blend
	const float TargetAds = (bADS && Weapon != 2) ? 1.f : 0.f;
	AdsAlpha = FMath::FInterpTo(AdsAlpha, TargetAds, Dt, 14.f);
	if (Cam) Cam->SetFieldOfView(FMath::Lerp(82.f, 58.f, AdsAlpha));

	// kickback recovery
	Kick = FMath::Max(0.f, Kick - Dt * 9.f);
	Spread = FMath::Max(0.f, Spread - Dt * 3.5f);

	// gentle idle/walk bob on the viewmodel
	const float Speed = GetVelocity().Size2D();
	BobT += Dt * (Speed > 10.f ? FMath::Clamp(Speed / 80.f, 0.5f, 3.f) : 0.6f);
	const float BobAmp = FMath::Clamp(Speed / 520.f, 0.f, 1.f) * (1.f - AdsAlpha * 0.7f);
	const FVector Bob(FMath::Sin(BobT * 2.f) * 0.5f * BobAmp, FMath::Cos(BobT) * 0.8f * BobAmp, FMath::Abs(FMath::Sin(BobT * 2.f)) * 0.7f * BobAmp);

	FVector Pos = FMath::Lerp(GUN_BASE, GUN_ADS, AdsAlpha);
	Pos.X -= Kick * 7.f;
	Pos += Bob;
	// weapon-specific tweaks: shotgun / grenade sit slightly differently
	if (Weapon == 1) Pos += FVector(-3.f, 1.5f, -1.f);
	GunRoot->SetRelativeLocation(Pos);
	GunRoot->SetRelativeRotation(FRotator(Kick * 2.4f, 0.f, 0.f));

	// muzzle flash
	if (FlashT > 0.f)
	{
		FlashT -= Dt;
		if (MuzzleFlash)
		{
			MuzzleFlash->SetVisibility(true);
			const float S = FMath::FRandRange(0.10f, 0.16f);
			MuzzleFlash->SetRelativeScale3D(FVector(S, S, S));
			MuzzleFlash->SetRelativeRotation(FRotator(0.f, 0.f, FMath::FRandRange(0.f, 360.f)));
		}
		if (MuzzleLight) MuzzleLight->SetIntensity(FMath::FRandRange(18000.f, 28000.f));
	}
	else
	{
		if (MuzzleFlash) MuzzleFlash->SetVisibility(false);
		if (MuzzleLight) MuzzleLight->SetIntensity(0.f);
	}

	if (HeldHideT > 0.f)
	{
		HeldHideT -= Dt;
		if (HeldHideT <= 0.f && HeldGrenade && Weapon == 2) HeldGrenade->SetVisibility(true);
	}
}

void AGrayboxCharacter::Tick(float DeltaSeconds)
{
	Super::Tick(DeltaSeconds);
	const float Dt = FMath::Min(DeltaSeconds, 0.05f);

	HandleInput(Dt);
	UpdateMovement(Dt);

	FireCD = FMath::Max(0.f, FireCD - Dt);
	SwitchT = FMath::Max(0.f, SwitchT - Dt);
	GrenadeCd = FMath::Max(0.f, GrenadeCd - Dt);
	if (bReloading)
	{
		ReloadT -= Dt;
		if (ReloadT <= 0.f)
		{
			bReloading = false;
			if (Weapon <= 1) Ammo[Weapon] = MagSize[Weapon];
		}
	}

	UpdateView(Dt);
}
