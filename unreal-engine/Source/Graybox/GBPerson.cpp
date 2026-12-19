#include "GBPerson.h"
#include "GBUtil.h"
#include "GBGore.h"
#include "GBArena.h"
#include "GBGameMode.h"
#include "Components/StaticMeshComponent.h"
#include "Components/BoxComponent.h"
#include "PhysicsEngine/PhysicsConstraintComponent.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "Engine/World.h"

namespace
{
	struct FBaseDef { float PX, PY, PZ; float SX, SY, SZ; float HP; float Mass; int32 Parent; bool bVital; };
	// Godot model.json positions (metres, Y up) and sizes; mirrored into our local axes.
	const FBaseDef GDefs[15] = {
		// pelvis
		{ 0.00377f, 1.04113f, 0.01847f, 0.34602f, 0.32330f, 0.25085f, 110.f, 10.0f, -1, true },
		// torso
		{ 0.00377f, 1.34213f, 0.02766f, 0.43177f, 0.47674f, 0.27909f, 150.f, 22.0f, 0, true },
		// head
		{ 0.00377f, 1.67815f, 0.02890f, 0.20099f, 0.32369f, 0.22366f, 55.f, 4.2f, 1, true },
		// upperarm_l
		{ 0.23783f, 1.34376f, 0.05311f, 0.15625f, 0.37109f, 0.17358f, 50.f, 2.4f, 1, false },
		// upperarm_r
		{ -0.23028f, 1.34377f, 0.05311f, 0.15625f, 0.37111f, 0.17358f, 50.f, 2.4f, 1, false },
		// forearm_l
		{ 0.28653f, 1.04661f, 0.04860f, 0.12303f, 0.33885f, 0.10096f, 42.f, 1.6f, 3, false },
		// forearm_r
		{ -0.27899f, 1.04659f, 0.04860f, 0.12303f, 0.33883f, 0.10096f, 42.f, 1.6f, 4, false },
		// hand_l
		{ 0.30673f, 0.80980f, 0.02036f, 0.10569f, 0.21641f, 0.11875f, 26.f, 0.6f, 5, false },
		// hand_r
		{ -0.29919f, 0.80980f, 0.02036f, 0.10569f, 0.21640f, 0.11875f, 26.f, 0.6f, 6, false },
		// thigh_l
		{ 0.09869f, 0.77535f, 0.01432f, 0.17913f, 0.51916f, 0.23097f, 72.f, 7.0f, 0, false },
		// thigh_r
		{ -0.09114f, 0.77535f, 0.01432f, 0.17913f, 0.51916f, 0.23097f, 72.f, 7.0f, 0, false },
		// shin_l
		{ 0.10298f, 0.33922f, 0.05083f, 0.13882f, 0.53050f, 0.20433f, 56.f, 4.0f, 9, false },
		// shin_r
		{ -0.09544f, 0.33922f, 0.05083f, 0.13882f, 0.53050f, 0.20433f, 56.f, 4.0f, 10, false },
		// foot_l
		{ 0.10053f, 0.06225f, -0.02176f, 0.12086f, 0.12465f, 0.31476f, 36.f, 1.1f, 11, false },
		// foot_r
		{ -0.09299f, 0.06225f, -0.02176f, 0.12086f, 0.12465f, 0.31476f, 36.f, 1.1f, 12, false },
		// pelvis end
	};
	// joint pivots (Godot metres) per part
	const FVector GPivots[15] = {
		FVector(0, 0, 0),
		FVector(0.001886f, 1.164565f, 0.026995f),
		FVector(0.001886f, 1.531934f, 0.052937f),
		FVector(0.181391f, 1.445408f, 0.052666f),
		FVector(-0.177619f, 1.445408f, 0.053208f),
		FVector(0.266578f, 1.191424f, 0.047967f),
		FVector(-0.262806f, 1.191424f, 0.048057f),
		FVector(0.312054f, 0.886294f, 0.031586f),
		FVector(-0.308282f, 0.886294f, 0.033169f),
		FVector(0.089979f, 1.021720f, 0.013481f),
		FVector(-0.086207f, 1.021720f, 0.014840f),
		FVector(0.097600f, 0.557917f, 0.036993f),
		FVector(-0.093828f, 0.557917f, 0.037744f),
		FVector(0.098745f, 0.101995f, 0.052165f),
		FVector(-0.094972f, 0.101995f, 0.051523f),
	};
}

FString AGrayboxPerson::PartName(int32 Index)
{
	static const TCHAR* Names[15] = {
		TEXT("pelvis"), TEXT("torso"), TEXT("head"),
		TEXT("upperarm_l"), TEXT("upperarm_r"), TEXT("forearm_l"), TEXT("forearm_r"),
		TEXT("hand_l"), TEXT("hand_r"), TEXT("thigh_l"), TEXT("thigh_r"),
		TEXT("shin_l"), TEXT("shin_r"), TEXT("foot_l"), TEXT("foot_r")
	};
	return Names[FMath::Clamp(Index, 0, 14)];
}

AGrayboxPerson::AGrayboxPerson()
{
	PrimaryActorTick.bCanEverTick = true;
	Root = CreateDefaultSubobject<USceneComponent>(TEXT("Root"));
	SetRootComponent(Root);
	for (int32 i = 0; i < P_NUM; ++i)
	{
		Parent[i] = -1;
		bDetached[i] = false;
		bDestroyed[i] = false;
		HP[i] = 1.f;
		MaxHP[i] = 1.f;
		MassKg[i] = 1.f;
	}
}

float AGrayboxPerson::RandRange(float A, float B)
{
	return FMath::FRandRange(A, B);
}

int32 AGrayboxPerson::PartFromComponent(const UPrimitiveComponent* Comp) const
{
	if (!Comp) return -1;
	for (int32 i = 0; i < PartComps.Num(); ++i)
	{
		if (PartComps[i] == Comp) return i;
	}
	return -1;
}

FVector AGrayboxPerson::GetChest() const
{
	if (PartComps.IsValidIndex(P_TORSO) && PartComps[P_TORSO]) return PartComps[P_TORSO]->GetComponentLocation();
	return GetActorLocation() + FVector(0, 0, 130.f);
}

void AGrayboxPerson::InitPerson(int32 Seed, bool bAI, const FLinearColor& Tint)
{
	FRandomStream RS(Seed);
	AIRandSeed = Seed;
	Height = RS.FRandRange(0.92f, 1.08f);
	Build = RS.FRandRange(0.88f, 1.15f);
	bAIEnabled = bAI;

	BuildParts(Tint);

	RootPos = GetActorLocation();
	RootYaw = GetActorRotation().Yaw;
	BodyHeight = 170.f * Height;

	// settle the pose immediately
	for (int32 i = 0; i < PartComps.Num(); ++i)
	{
		const FTransform T(FRotator(0.f, RootYaw, 0.f), RootPos);
		FVector WP = T.TransformPosition(LPos[i]);
		PartComps[i]->SetWorldLocationAndRotation(WP, T.GetRotation());
	}
	ApplyPose(0.f);
	AITimer = RS.FRandRange(0.3f, 2.0f);
}

void AGrayboxPerson::BuildParts(const FLinearColor& Tint)
{
	UMaterialInstanceDynamic* Mat = GB::ColorMat(this, Tint, 0.62f);
	SkinMat = Mat;
	VisorMat = GB::ColorMat(this, FLinearColor(0.36f, 0.37f, 0.40f), 0.7f);
	WoundMat = GB::ColorMat(this, FLinearColor(0.12f, 0.008f, 0.008f), 0.4f);

	PartComps.Reset();
	JointComps.Reset();
	WoundComps.Reset();

	for (int32 i = 0; i < P_NUM; ++i)
	{
		const FBaseDef& D = GDefs[i];
		Parent[i] = D.Parent;
		// local pos: godot (x,y,z) -> UE local cm (X=-z, Y=-x, Z=y), scaled by build/height
		LPos[i] = FVector(-D.PZ * Build * 100.f, -D.PX * Build * 100.f, D.PY * Height * 100.f);
		// size: godot size x(build) y(height) z(build) -> UE (x=z*build, y=x*build, z=y*height)
		LSize[i] = FVector(D.SZ * Build * 100.f, D.SX * Build * 100.f, D.SY * Height * 100.f);
		LPivot[i] = (i == P_PELVIS) ? FVector::ZeroVector : FVector(-GPivots[i].Z * Build * 100.f, -GPivots[i].X * Build * 100.f, GPivots[i].Y * Height * 100.f);
		MaxHP[i] = D.HP;
		HP[i] = D.HP;
		MassKg[i] = D.Mass * Height * Build * Build;
		bDetached[i] = false;
		bDestroyed[i] = false;

		UStaticMeshComponent* C = NewObject<UStaticMeshComponent>(this);
		C->SetStaticMesh(GB::CubeMesh());
		C->SetMobility(EComponentMobility::Movable);
		C->SetMaterial(0, SkinMat);
		C->SetCollisionObjectType(ECC_PhysicsBody);
		C->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
		C->SetCollisionResponseToAllChannels(ECR_Block);
		C->SetGenerateOverlapEvents(false);
		C->SetLinearDamping(0.08f);
		C->SetAngularDamping(0.5f);
		C->SetupAttachment(Root);
		C->RegisterComponent();
		AddInstanceComponent(C);
		C->SetWorldScale3D(LSize[i] / 100.f);
		PartComps.Add(C);
	}

	// dark visor strip on the head so facing reads clearly (front is +X local)
	{
		UStaticMeshComponent* Head = PartComps[P_HEAD];
		UStaticMeshComponent* Visor = NewObject<UStaticMeshComponent>(this);
		Visor->SetStaticMesh(GB::CubeMesh());
		Visor->SetMobility(EComponentMobility::Movable);
		Visor->SetMaterial(0, VisorMat);
		Visor->SetCollisionEnabled(ECollisionEnabled::NoCollision);
		Visor->SetupAttachment(Head);
		Visor->RegisterComponent();
		AddInstanceComponent(Visor);
		FVector HeadScale = Head->GetComponentScale();
		HeadScale.X = FMath::Max(HeadScale.X, 0.01f); HeadScale.Y = FMath::Max(HeadScale.Y, 0.01f); HeadScale.Z = FMath::Max(HeadScale.Z, 0.01f);
		Visor->SetRelativeLocation(FVector(0.42f, 0.f, 0.03f) * LSize[P_HEAD] / HeadScale);
		Visor->SetRelativeScale3D(FVector(0.05f, 0.62f, 0.08f) * LSize[P_HEAD] / HeadScale);
	}

	// physics joints
	for (int32 i = 0; i < P_NUM; ++i)
	{
		if (Parent[i] < 0) { JointComps.Add(nullptr); continue; }
		UPhysicsConstraintComponent* J = NewObject<UPhysicsConstraintComponent>(this);
		J->SetMobility(EComponentMobility::Movable);
		J->SetupAttachment(Root);
		J->RegisterComponent();
		AddInstanceComponent(J);
		J->SetWorldLocation(LPivot[i] + RootPos);
		J->SetConstrainedComponents(PartComps[i], NAME_None, PartComps[Parent[i]], NAME_None);
		J->SetDisableCollision(true);
		J->SetLinearXLimit(ELinearConstraintMotion::LCM_Limited, 3.f);
		J->SetLinearYLimit(ELinearConstraintMotion::LCM_Limited, 3.f);
		J->SetLinearZLimit(ELinearConstraintMotion::LCM_Limited, 3.f);
		J->SetAngularSwing1Limit(EAngularConstraintMotion::ACM_Limited, 55.f);
		J->SetAngularSwing2Limit(EAngularConstraintMotion::ACM_Limited, 55.f);
		J->SetAngularTwistLimit(EAngularConstraintMotion::ACM_Limited, 35.f);
		JointComps.Add(J);
	}

	// wound mark pool
	WoundCount = 0;
	NextWound = 0;
	for (int32 i = 0; i < MaxWounds; ++i)
	{
		UStaticMeshComponent* W = NewObject<UStaticMeshComponent>(this);
		W->SetStaticMesh(GB::CubeMesh());
		W->SetMobility(EComponentMobility::Movable);
		W->SetMaterial(0, WoundMat);
		W->SetCollisionEnabled(ECollisionEnabled::NoCollision);
		W->SetVisibility(false);
		W->RegisterComponent();
		AddInstanceComponent(W);
		WoundComps.Add(W);
	}
}

void AGrayboxPerson::ApplyPose(float Dt)
{
	const FQuat RootQ(FRotator(0.f, RootYaw, 0.f));
	const FVector RootLoc = RootPos;

	auto JointRot = [this](int32 i) -> FQuat
	{
		// limb swing around the joint pivot, in local space (pitch about local Y axis)
		float Swing = 0.f;
		if (WalkSpeed > 5.f)
		{
			const float Amp = FMath::Clamp(WalkSpeed / 140.f, 0.f, 1.4f);
			if (i == P_THIGH_L) Swing = FMath::Sin(WalkPhase) * 26.f * Amp;
			else if (i == P_THIGH_R) Swing = -FMath::Sin(WalkPhase) * 26.f * Amp;
			else if (i == P_SHIN_L) Swing = -FMath::Max(0.f, FMath::Sin(WalkPhase - 0.9f)) * 34.f * Amp;
			else if (i == P_SHIN_R) Swing = -FMath::Max(0.f, -FMath::Sin(WalkPhase - 0.9f)) * 34.f * Amp;
			else if (i == P_UPPERARM_L) Swing = -FMath::Sin(WalkPhase) * 16.f * Amp;
			else if (i == P_UPPERARM_R) Swing = FMath::Sin(WalkPhase) * 16.f * Amp;
			else if (i == P_FOREARM_L || i == P_FOREARM_R) Swing = 8.f * Amp;
		}
		if (i == P_UPPERARM_L) Swing += 4.f;
		if (i == P_UPPERARM_R) Swing -= 4.f;
		// recoil / stagger lean on torso and head
		if (StaggerT > 0.f)
		{
			float A = StaggerT / 0.35f;
			if (i == P_TORSO) Swing += StaggerDir.X * 22.f * A;
			if (i == P_HEAD) Swing += StaggerDir.X * 16.f * A;
		}
		// breathing bob
		if (i == P_TORSO) Swing += FMath::Sin(Clock * 1.4f) * 0.8f;
		return FQuat(FRotator(Swing, 0.f, 0.f));
	};

	// world transform per part, walking the hierarchy so limbs follow their parents
	FVector WPos[P_NUM];
	FQuat WRot[P_NUM];
	for (int32 i = 0; i < P_NUM; ++i)
	{
		FQuat Rot = FQuat::Identity;
		FVector Pos = LPos[i];
		if (Parent[i] >= 0 && !bDetached[Parent[i]])
		{
			const int32 P = Parent[i];
			// rotate around joint pivot
			const FQuat J = JointRot(i);
			FVector Rel = LPos[i] - LPivot[i];
			Pos = LPivot[i] + J.RotateVector(Rel);
		}
		else
		{
			// detached or root
		}
		WRot[i] = RootQ * Rot;
		WPos[i] = RootLoc + RootQ.RotateVector(Pos);
		for (int32 c = 0; c < P_NUM; ++c)
		{
			if (Parent[c] == i && !bDetached[c])
			{
				// handled implicitly by using LPivot and parent's base placement below
			}
		}
	}

	// Simple hierarchy: recompute properly walking parent transforms (rooted at pelvis)
	for (int32 i = 0; i < P_NUM; ++i)
	{
		if (bDetached[i]) continue;
		// pose position in local space: start from rest, apply limb pivot swings for this part and ancestors
		FVector Pos = LPos[i];
		int32 Cur = i;
		while (Cur >= 0 && Parent[Cur] >= 0 && !bDetached[Parent[Cur]])
		{
			const int32 Par = Parent[Cur];
			const FQuat J = JointRot(Cur);
			// rotate this part's rest offset from parent pivot
			Pos = LPivot[Cur] + J.RotateVector(Pos - LPivot[Cur]);
			Cur = Par;
		}
		WRot[i] = RootQ;
		WPos[i] = RootLoc + RootQ.RotateVector(Pos);
	}

	for (int32 i = 0; i < P_NUM; ++i)
	{
		if (bDetached[i] || !PartComps.IsValidIndex(i) || !PartComps[i]) continue;
		PartComps[i]->SetWorldLocationAndRotation(WPos[i], WRot[i]);
	}

	// keep the visor oriented (it is attached to head, nothing to do)
}

void AGrayboxPerson::SetAI(bool bOn)
{
	bAIEnabled = bOn;
	if (!bOn) { AISpeed = 0.f; AITimer = 0.3f; }
}

void AGrayboxPerson::OnNoise(const FVector& From, float RadiusMeters, bool bLoud)
{
	if (!bAIEnabled || bDead || bPhysical) return;
	const float Dist = FVector::Dist2D(RootPos, From);
	if (Dist > RadiusMeters * 100.f) return;
	FVector Away = RootPos - From;
	Away.Z = 0.f;
	if (Away.SizeSquared() < 1.f) Away = FVector(FMath::FRandRange(-1.f, 1.f), FMath::FRandRange(-1.f, 1.f), 0.f);
	AIFleeDir = Away.GetSafeNormal();
	AIFleeT = FMath::FRandRange(1.6f, 3.6f) * (bLoud ? 1.f : 0.6f);
}

void AGrayboxPerson::GoPhysical()
{
	if (bPhysical) return;
	bPhysical = true;
	for (int32 i = 0; i < P_NUM; ++i)
	{
		if (bDetached[i]) continue;
		UStaticMeshComponent* C = PartComps[i];
		if (!C) continue;
		C->SetSimulatePhysics(true);
		C->SetEnableGravity(true);
		C->SetMassOverrideInKg(NAME_None, MassKg[i], true);
	}
}

void AGrayboxPerson::AddWound(int32 Part, const FVector& WorldPos, const FVector& Dir)
{
	if (!PartComps.IsValidIndex(Part) || !PartComps[Part]) return;
	if (WoundComps.Num() == 0) return;
	UStaticMeshComponent* W = WoundComps[NextWound];
	NextWound = (NextWound + 1) % WoundComps.Num();
	W->SetVisibility(true);
	W->AttachToComponent(PartComps[Part], FAttachmentTransformRules::KeepWorldTransform);
	const FVector N = (-Dir).GetSafeNormal();
	const FQuat Q = FRotationMatrix::MakeFromX(N).ToQuat();
	W->SetWorldLocationAndRotation(WorldPos + N * 1.2f, Q);
	W->SetWorldScale3D(FVector(1.2f, FMath::FRandRange(5.f, 9.f), FMath::FRandRange(5.f, 9.f)));
	WoundCount++;
}

void AGrayboxPerson::Sever(int32 Part, const FVector& Dir, float Push)
{
	if (Part < 0 || Part >= P_NUM || bDetached[Part]) return;

	// group: the part and every still-attached descendant
	TArray<int32> Group;
	Group.Add(Part);
	for (int32 i = 0; i < Group.Num(); ++i)
	{
		for (int32 c = 0; c < P_NUM; ++c)
		{
			if (Parent[c] == Group[i] && !bDetached[c] && !Group.Contains(c)) Group.Add(c);
		}
	}

	// break the joint to the parent
	if (JointComps.IsValidIndex(Part) && JointComps[Part])
	{
		JointComps[Part]->SetConstrainedComponents(nullptr, NAME_None, nullptr, NAME_None);
		JointComps[Part]->SetComponentTickEnabled(false);
	}

	const FVector PushDir = Dir.GetSafeNormal();
	for (int32 Idx : Group)
	{
		bDetached[Idx] = true;
		UStaticMeshComponent* C = PartComps[Idx];
		if (!C) continue;
		if (!bPhysical)
		{
			// leave the actor root transform but simulate this piece on its own
			C->SetSimulatePhysics(true);
			C->SetEnableGravity(true);
			C->SetMassOverrideInKg(NAME_None, MassKg[Idx], true);
		}
		C->SetPhysicsLinearVelocity(PushDir * Push * 130.f + FVector(FMath::FRandRange(-25.f, 25.f), FMath::FRandRange(-25.f, 25.f), 60.f));
		C->SetPhysicsAngularVelocityInDegrees(FVector(FMath::FRandRange(-220.f, 220.f), FMath::FRandRange(-120.f, 120.f), FMath::FRandRange(-220.f, 220.f)));
	}

	// stump spray
	if (AGrayboxGameMode* GM = Cast<AGrayboxGameMode>(GetWorld()->GetAuthGameMode()))
	{
		if (AGrayboxGore* G = GM->GetGore())
		{
			int32 P = Parent[Part];
			FVector Stump = (P >= 0 && PartComps.IsValidIndex(P) && PartComps[P]) ? PartComps[P]->GetComponentLocation() : GetActorLocation() + FVector(0, 0, 120.f);
			G->Spray(Stump, FVector(0, 0, 1) + PushDir * 0.3f, 18, 1.5f, 30.f, 1.2f);
			G->Gibs(Stump, PushDir, 3, 2.5f);
		}
	}
}

void AGrayboxPerson::OnPartDestroyed(int32 Part, const FVector& WorldPos, const FVector& Dir, float Dmg)
{
	if (bDestroyed[Part]) return;
	bDestroyed[Part] = true;
	switch (Part)
	{
	case P_HEAD:
		Collapse(TEXT("HEADSHOT"), Part, Dir, Dmg);
		Sever(Part, Dir, 1.f);
		break;
	case P_TORSO:
		Collapse(TEXT("TORSO DESTROYED"), Part, Dir, Dmg);
		break;
	case P_PELVIS:
		Collapse(TEXT("TORSO DESTROYED"), Part, Dir, Dmg);
		break;
	case P_THIGH_L:
	case P_THIGH_R:
		Collapse(TEXT("LEG BLOWN OFF"), Part, Dir, Dmg);
		Sever(Part, Dir, 1.f);
		break;
	default:
		Sever(Part, Dir, 1.f);
		break;
	}
}

void AGrayboxPerson::Collapse(const FString& Reason, int32 CausePart, const FVector& Dir, float Dmg)
{
	if (bDead) return;
	bDead = true;
	DeathReason = Reason;
	GoPhysical();
	if (CausePart >= 0 && CausePart < P_NUM && PartComps.IsValidIndex(CausePart) && PartComps[CausePart] && !bDetached[CausePart])
	{
		const FVector Push = Dir.GetSafeNormal() * 520.f;
		PartComps[CausePart]->AddImpulse(Push, NAME_None, true);
	}
	// headshot: let the body drop where it stands with a small slump
	if (CausePart == P_HEAD && PartComps[P_TORSO])
	{
		PartComps[P_TORSO]->AddTorqueInRadians(FVector(FMath::FRandRange(-60.f, 60.f), FMath::FRandRange(-80.f, 80.f), 20.f), NAME_None, true);
	}

	if (AGrayboxGameMode* GM = Cast<AGrayboxGameMode>(GetWorld()->GetAuthGameMode()))
	{
		GM->NotifyPersonDied(this, Reason);
		if (AGrayboxGore* G = GM->GetGore())
		{
			if (CausePart == P_HEAD)
			{
				const FVector Neck = GetChest() + FVector(0, 0, 40.f);
				G->Spray(Neck, FVector(0, 0, 1), 30, 1.6f, 22.f, 1.4f);
			}
			G->StartPool(FVector(RootPos.X, RootPos.Y, 0.f), 140.f);
		}
	}
}

void AGrayboxPerson::RegisterHitReaction(int32 Part, const FVector& WorldPos, const FVector& Dir, float Dmg)
{
	if (bDead || bPhysical) return;
	const FVector LocalDir = FRotator(0.f, -RootYaw, 0.f).RotateVector(Dir.GetSafeNormal());
	StaggerT = 0.35f;
	StaggerDir = LocalDir;

	bool bKnock = false;
	const float Effective = Dmg;
	switch (Part)
	{
	case P_HEAD:
		bKnock = Effective >= 25.f;
		break;
	case P_TORSO:
		TorsoAccum += Effective;
		bKnock = TorsoAccum >= 66.f;
		break;
	case P_PELVIS:
		PelvisAccum += Effective;
		bKnock = PelvisAccum >= 45.f;
		break;
	case P_THIGH_L: case P_SHIN_L: case P_FOOT_L:
	case P_THIGH_R: case P_SHIN_R: case P_FOOT_R:
	{
		const int32 Side = (Part == P_THIGH_L || Part == P_SHIN_L || Part == P_FOOT_L) ? 0 : 1;
		LegAccum[Side] += Effective;
		LegHits[Side].Add(Clock);
		while (LegHits[Side].Num() > 0 && Clock - LegHits[Side][0] > 2.5f) LegHits[Side].RemoveAt(0);
		bKnock = LegAccum[Side] >= 50.f || LegHits[Side].Num() >= 2;
		break;
	}
	default:
		break;
	}

	if (bKnock)
	{
		// knocked off their feet: real ragdoll, then they try to get back up
		bPhysical = true;
		GoPhysical();
		if (PartComps.IsValidIndex(Part) && PartComps[Part])
		{
			PartComps[Part]->AddImpulse(Dir.GetSafeNormal() * 260.f + FVector(0, 0, 40.f), NAME_None, true);
		}
		if (PartComps[P_PELVIS]) PartComps[P_PELVIS]->AddImpulse(FVector(LocalDir.X * 160.f, LocalDir.Y * 160.f, 0.f), NAME_None, true);
		bDownTimerActive = true;
		DownTime = 0.f;
		WalkSpeed = 0.f;
	}
}

void AGrayboxPerson::TakeHit(int32 Part, const FVector& WorldPos, const FVector& Dir, float Damage, float Impulse)
{
	if (Part < 0 || Part >= P_NUM) return;

	AGrayboxGameMode* GM = Cast<AGrayboxGameMode>(GetWorld()->GetAuthGameMode());
	AGrayboxGore* G = GM ? GM->GetGore() : nullptr;

	// a loose severed piece is just meat now
	if (bDetached[Part])
	{
		if (PartComps[Part] && PartComps[Part]->IsSimulatingPhysics())
		{
			PartComps[Part]->AddImpulse(Dir.GetSafeNormal() * 220.f * Impulse, NAME_None, true);
		}
		if (G)
		{
			G->Spray(WorldPos, -Dir * 0.2f + FVector(0, 0, 0.3f), 6, 1.f, 40.f, 0.9f);
		}
		return;
	}

	float Mult = 1.f;
	if (Part == P_HEAD) Mult = 2.2f;
	else if (Part == P_TORSO) Mult = 1.15f;
	else if (Part == P_PELVIS) Mult = 1.05f;
	const float Dmg = Damage * Mult;

	AddWound(Part, WorldPos, Dir);
	if (G)
	{
		const int32 GoreLvl = GM ? GM->GoreLevel : 2;
		const int32 Drops = GoreLvl == 0 ? 4 : (GoreLvl == 1 ? 9 : 16);
		G->Spray(WorldPos, -Dir * 0.35f + FVector(0, 0, 0.25f), Drops, 1.1f, 40.f, 1.f);
		if (GM)
		{
			G->StartPool(FVector(RootPos.X, RootPos.Y, 0.f), 46.f + Dmg * 0.7f);
		}
	}

	if (bDead)
	{
		if (PartComps[Part] && PartComps[Part]->IsSimulatingPhysics())
		{
			PartComps[Part]->AddImpulse(Dir.GetSafeNormal() * 320.f * Impulse, NAME_None, true);
		}
		if (G) G->StartPool(FVector(RootPos.X, RootPos.Y, 0.f), 150.f);
		return;
	}

	HP[Part] -= Dmg;
	if (HP[Part] <= 0.f)
	{
		OnPartDestroyed(Part, WorldPos, Dir, Dmg);
		if (bDead)
		{
			if (G) G->StartPool(FVector(RootPos.X, RootPos.Y, 0.f), 160.f);
			return;
		}
	}
	if (bPhysical)
	{
		// knocked down (still alive): shove the simulated part
		if (PartComps[Part] && PartComps[Part]->IsSimulatingPhysics())
		{
			PartComps[Part]->AddImpulse(Dir.GetSafeNormal() * 320.f * Impulse, NAME_None, true);
		}
		return;
	}
	RegisterHitReaction(Part, WorldPos, Dir, Dmg);
}

void AGrayboxPerson::Blast(const FVector& Center, float Radius, float Power)
{
	const FVector Ref = GetChest();
	const FVector Off = Ref - Center;
	const float Dist = Off.Size();
	if (Dist > Radius) return;
	const float F = FMath::Pow(1.f - Dist / Radius, 1.5f) * Power;
	if (F < 0.02f) return;

	const FVector Dir = Dist > 1.f ? Off / Dist : FVector(0, 0, 1);
	AGrayboxGameMode* GM = Cast<AGrayboxGameMode>(GetWorld()->GetAuthGameMode());
	AGrayboxGore* G = GM ? GM->GetGore() : nullptr;

	// closest parts take most of the blast
	TArray<TPair<float, int32>> Near;
	for (int32 i = 0; i < P_NUM; ++i)
	{
		if (bDetached[i] || !PartComps[i]) continue;
		Near.Add(TPair<float, int32>(FVector::Dist(PartComps[i]->GetComponentLocation(), Center), i));
	}
	Near.Sort([](const TPair<float, int32>& A, const TPair<float, int32>& B) { return A.Key < B.Key; });

	const float Share[5] = { 0.36f, 0.24f, 0.16f, 0.12f, 0.12f };
	const float Total = 150.f * F;
	const int32 N = FMath::Min(5, Near.Num());
	for (int32 k = 0; k < N; ++k)
	{
		if (bDead && k > 2) break;
		const int32 Idx = Near[k].Value;
		if (bDetached[Idx]) continue;
		const float Dmg = Total * Share[k];
		HP[Idx] -= Dmg;
		if (G)
		{
			G->Spray(PartComps[Idx]->GetComponentLocation(), Dir, 10, 1.4f, 50.f, 1.2f);
		}
		if (HP[Idx] <= 0.f && !bDestroyed[Idx])
		{
			OnPartDestroyed(Idx, PartComps[Idx]->GetComponentLocation(), Dir, Dmg * 1.5f);
		}
	}

	if (bDead)
	{
		for (int32 i = 0; i < P_NUM; ++i)
		{
			if (PartComps[i] && PartComps[i]->IsSimulatingPhysics())
			{
				const float Pf = FMath::Clamp(1.f - FVector::Dist(PartComps[i]->GetComponentLocation(), Center) / Radius, 0.f, 1.f);
				PartComps[i]->AddImpulse((Dir * 6.f + FVector(0, 0, 3.5f)) * 65.f * Pf * Power, NAME_None, true);
			}
		}
		return;
	}

	bPhysical = true;
	GoPhysical();
	for (int32 i = 0; i < P_NUM; ++i)
	{
		if (bDetached[i] || !PartComps[i]) continue;
		const FVector PD = PartComps[i]->GetComponentLocation() - Center;
		const float Pf = FMath::Clamp(1.f - PD.Size() / Radius, 0.f, 1.f);
		const FVector PDir = PD.Size() > 1.f ? PD.GetSafeNormal() : FVector(0, 0, 1);
		PartComps[i]->AddImpulse((PDir * 7.5f + FVector(0, 0, 3.5f)) * 65.f * Pf * Power * FMath::FRandRange(0.8f, 1.15f), NAME_None, true);
	}
	Collapse(TEXT("BLOWN APART"), -1, Dir, 80.f);
	if (G && F > 0.3f)
	{
		G->Gibs(Ref, Dir, FMath::Clamp(int32(3 + F * 8.f), 3, 14), 3.f + F * 3.f);
	}
}

void AGrayboxPerson::UpdateAI(float Dt)
{
	if (!bAIEnabled || bDead || bPhysical) { WalkSpeed = 0.f; return; }

	const AGrayboxArena* Arena = nullptr;
	if (AGrayboxGameMode* GM = Cast<AGrayboxGameMode>(GetWorld()->GetAuthGameMode()))
	{
		Arena = GM->GetArena();
	}

	if (AIFleeT > 0.f)
	{
		AIFleeT -= Dt;
		AIDir = AIFleeDir;
		AISpeed = 320.f;
	}
	else
	{
		AITimer -= Dt;
		if (AITimer <= 0.f)
		{
			// pick a new goal: mostly wander, sometimes pause
			if (FMath::FRand() < 0.25f)
			{
				AISpeed = 0.f;
				AITimer = FMath::FRandRange(0.6f, 2.2f);
			}
			else
			{
				float A = FMath::FRandRange(0.f, 2.f * PI);
				AIDir = FVector(FMath::Cos(A), FMath::Sin(A), 0.f);
				AISpeed = FMath::FRandRange(88.f, 145.f);
				AITimer = FMath::FRandRange(2.0f, 4.5f);
			}
		}
	}

	// avoid walls / props with a look-ahead trace
	if (AISpeed > 0.f && Arena)
	{
		FVector From = RootPos + FVector(0, 0, 90.f);
		FVector To = From + AIDir * 190.f;
		if (Arena->TraceWall(From, To))
		{
			// turn away from the blocked direction
			float A = FMath::FRandRange(0.9f, 2.4f) * (FMath::FRand() < 0.5f ? 1.f : -1.f);
			AIDir = AIDir.RotateAngleAxis(FMath::RadiansToDegrees(A), FVector::UpVector);
			AITimer = FMath::FRandRange(0.8f, 1.8f);
		}
	}

	if (AISpeed > 0.f)
	{
		RootPos += AIDir * AISpeed * Dt;
		RootPos.X = FMath::Clamp(RootPos.X, -1980.f, 1980.f);
		RootPos.Y = FMath::Clamp(RootPos.Y, -1980.f, 1980.f);
		const float WantYaw = FMath::RadiansToDegrees(FMath::Atan2(AIDir.Y, AIDir.X));
		float Delta = FMath::FindDeltaAngleDegrees(RootYaw, WantYaw);
		RootYaw += FMath::Clamp(Delta, -240.f * Dt, 240.f * Dt);
		WalkPhase += AISpeed * Dt * 0.028f;
	}
	else
	{
		WalkPhase = 0.f;
	}
	WalkSpeed = AISpeed;
}

void AGrayboxPerson::Tick(float DeltaSeconds)
{
	Super::Tick(DeltaSeconds);
	const float Dt = FMath::Min(DeltaSeconds, 0.05f);
	Clock += Dt;

	// damage accumulators decay
	TorsoAccum = FMath::Max(0.f, TorsoAccum - 14.f * Dt);
	PelvisAccum = FMath::Max(0.f, PelvisAccum - 14.f * Dt);
	LegAccum[0] = FMath::Max(0.f, LegAccum[0] - 14.f * Dt);
	LegAccum[1] = FMath::Max(0.f, LegAccum[1] - 14.f * Dt);
	if (StaggerT > 0.f) StaggerT = FMath::Max(0.f, StaggerT - Dt);

	if (!bDead)
	{
		if (bPhysical)
		{
			// knocked down, alive: after a moment, get back up where the body lies
			if (bDownTimerActive)
			{
				DownTime += Dt;
				if (DownTime > 2.8f)
				{
					bool bStill = true;
					for (int32 i = 0; i < P_NUM && bStill; ++i)
					{
						if (!bDetached[i] && PartComps[i])
						{
							const FVector V = PartComps[i]->GetPhysicsLinearVelocity();
							if (V.SizeSquared() > 70.f * 70.f) bStill = false;
						}
					}
					if (bStill || DownTime > 5.f)
					{
						// stand back up at the pelvis's position
						FVector P = RootPos;
						if (PartComps[P_PELVIS]) P = PartComps[P_PELVIS]->GetComponentLocation();
						RootPos = FVector(FMath::Clamp(P.X, -1950.f, 1950.f), FMath::Clamp(P.Y, -1950.f, 1950.f), 0.f);
						bPhysical = false;
						bDownTimerActive = false;
						for (int32 i = 0; i < P_NUM; ++i)
						{
							if (bDetached[i] || !PartComps[i]) continue;
							PartComps[i]->SetSimulatePhysics(false);
							PartComps[i]->SetWorldLocationAndRotation(RootPos + FVector(0, 0, LPos[i].Z), FRotator(0.f, RootYaw, 0.f));
						}
						TorsoAccum = 0.f; PelvisAccum = 0.f;
						WalkSpeed = 0.f;
					}
				}
			}
			else
			{
				// Sever may have left us physical without a timer (e.g. arm blown off); stand up
				bDownTimerActive = true;
				DownTime = 0.f;
			}
		}
		else
		{
			UpdateAI(Dt);
			ApplyPose(Dt);
		}
	}
	else
	{
		// dead: occasional blood pool growth where the body lies
		DropTimer -= Dt;
		if (DropTimer <= 0.f)
		{
			DropTimer = 1.4f;
			if (AGrayboxGameMode* GM = Cast<AGrayboxGameMode>(GetWorld()->GetAuthGameMode()))
			{
				if (AGrayboxGore* G = GM->GetGore())
				{
					FVector Pos = RootPos;
					if (PartComps[P_TORSO] && PartComps[P_TORSO]->IsSimulatingPhysics())
					{
						Pos = PartComps[P_TORSO]->GetComponentLocation();
					}
					G->StartPool(FVector(Pos.X, Pos.Y, 0.f), 190.f);
				}
			}
		}
	}
}
