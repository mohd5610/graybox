#include "GBGore.h"
#include "GBUtil.h"
#include "Components/StaticMeshComponent.h"
#include "Components/PointLightComponent.h"
#include "Materials/MaterialInstanceDynamic.h"

namespace
{
	const int32 MAX_DROPS = 160;
	const int32 MAX_SPLATS = 320;
	const int32 MAX_POOLS = 160;
	const int32 MAX_GIBS = 40;
}

AGrayboxGore::AGrayboxGore()
{
	PrimaryActorTick.bCanEverTick = true;
	Root = CreateDefaultSubobject<USceneComponent>(TEXT("Root"));
	SetRootComponent(Root);
}

void AGrayboxGore::BeginPlay()
{
	Super::BeginPlay();

	BloodMat = GB::ColorMat(this, FLinearColor(0.42f, 0.02f, 0.02f), 0.35f);
	PoolMat = GB::ColorMat(this, FLinearColor(0.16f, 0.008f, 0.008f), 0.25f);
	GibMat = GB::ColorMat(this, FLinearColor(0.38f, 0.025f, 0.02f), 0.5f);
	HoleMat = GB::ColorMat(this, FLinearColor(0.03f, 0.03f, 0.035f), 0.9f);
	DustMat = GB::ColorMat(this, FLinearColor(0.55f, 0.54f, 0.52f), 0.95f);
	Mats.Add(BloodMat); Mats.Add(PoolMat); Mats.Add(GibMat); Mats.Add(HoleMat); Mats.Add(DustMat);

	auto MakeComp = [this](UStaticMesh* Mesh, UMaterialInstanceDynamic* Mat) -> UStaticMeshComponent*
	{
		UStaticMeshComponent* C = NewObject<UStaticMeshComponent>(this);
		C->SetStaticMesh(Mesh);
		C->SetMobility(EComponentMobility::Movable);
		if (Mat) C->SetMaterial(0, Mat);
		C->SetCollisionEnabled(ECollisionEnabled::NoCollision);
		C->SetupAttachment(Root);
		C->RegisterComponent();
		AddInstanceComponent(C);
		C->SetVisibility(false);
		PooledComps.Add(C);
		return C;
	};

	Drops.SetNum(MAX_DROPS);
	for (int32 i = 0; i < MAX_DROPS; ++i)
	{
		Drops[i].Comp = MakeComp(GB::SphereMesh(), BloodMat);
	}
	Splats.SetNum(MAX_SPLATS);
	for (int32 i = 0; i < MAX_SPLATS; ++i)
	{
		Splats[i].Comp = MakeComp(GB::CylinderMesh(), PoolMat);
	}
	Pools.SetNum(MAX_POOLS);
	for (int32 i = 0; i < MAX_POOLS; ++i)
	{
		Pools[i].Comp = MakeComp(GB::CylinderMesh(), PoolMat);
	}
	GibList.SetNum(MAX_GIBS);
	for (int32 i = 0; i < MAX_GIBS; ++i)
	{
		GibList[i].Comp = MakeComp(GB::CubeMesh(), GibMat);
	}
}

void AGrayboxGore::Spray(const FVector& Pos, const FVector& Dir, int32 Amount, float Speed, float SpreadDeg, float Size)
{
	if (Amount <= 0) return;
	const float SpreadRad = FMath::DegreesToRadians(SpreadDeg);
	const FRotator Base = Dir.GetSafeNormal().Rotation();
	for (int32 i = 0; i < Amount; ++i)
	{
		int32 Idx = -1;
		for (int32 Try = 0; Try < MAX_DROPS; ++Try)
		{
			int32 C = (NextDrop + Try) % MAX_DROPS;
			if (!Drops[C].bActive) { Idx = C; NextDrop = (C + 1) % MAX_DROPS; break; }
		}
		if (Idx < 0) return;
		FDrop& D = Drops[Idx];
		D.bActive = true;
		D.Age = 0.f;
		D.Size = FMath::FRandRange(0.6f, 1.3f) * Size;
		FRotator R = Base;
		R.Pitch += FMath::FRandRange(-SpreadDeg, SpreadDeg);
		R.Yaw += FMath::FRandRange(-SpreadRad, SpreadRad) * 57.3f;
		R.Roll = FMath::FRandRange(-SpreadDeg, SpreadDeg);
		D.Vel = R.Vector() * FMath::FRandRange(180.f, 520.f) * Speed + FVector(0, 0, 80.f);
		D.Comp->SetWorldLocation(Pos);
		D.Comp->SetWorldScale3D(FVector(D.Size * 1.8f));
		D.Comp->SetVisibility(true);
		ActiveDrops++;
	}
}

void AGrayboxGore::SpawnSplat(const FVector& Pos, float Size, bool bOnWall, const FVector& Normal)
{
	int32 Idx = -1;
	for (int32 Try = 0; Try < MAX_SPLATS; ++Try)
	{
		int32 C = (NextSplat + Try) % MAX_SPLATS;
		if (!Splats[C].bActive) { Idx = C; NextSplat = (C + 1) % MAX_SPLATS; break; }
	}
	if (Idx < 0) return;
	FSplat& S = Splats[Idx];
	S.bActive = true;
	S.Comp->SetMaterial(0, bOnWall ? HoleMat : PoolMat);
	if (bOnWall)
	{
		// flat mark projected on the surface
		FRotator R = Normal.Rotation();
		S.Comp->SetWorldLocation(Pos + Normal * 1.5f);
		S.Comp->SetWorldRotation(R);
		S.Comp->SetWorldScale3D(FVector(Size * 0.001f, Size * 0.001f, 0.008f));
	}
	else
	{
		S.Comp->SetWorldLocation(FVector(Pos.X, Pos.Y, 1.2f));
		S.Comp->SetWorldRotation(FRotator::ZeroRotator);
		S.Comp->SetWorldScale3D(FVector(Size * 0.01f, Size * 0.01f, 0.012f));
	}
	S.Comp->SetVisibility(true);
}

void AGrayboxGore::StartPool(const FVector& Pos, float Size)
{
	int32 Idx = -1;
	for (int32 Try = 0; Try < MAX_POOLS; ++Try)
	{
		int32 C = (NextPool + Try) % MAX_POOLS;
		if (!Pools[C].bActive) { Idx = C; NextPool = (C + 1) % MAX_POOLS; break; }
	}
	if (Idx < 0) return;
	FPool& P = Pools[Idx];
	P.bActive = true;
	P.Pos = FVector(Pos.X, Pos.Y, 1.0f);
	P.Size = FMath::Max(4.f, Size * 0.25f);
	P.Target = Size;
	P.Dur = 1.5f;
	P.T = 0.f;
	P.Comp->SetWorldLocation(P.Pos);
	P.Comp->SetWorldRotation(FRotator::ZeroRotator);
	P.Comp->SetWorldScale3D(FVector(P.Size * 0.01f, P.Size * 0.01f, 0.010f));
	P.Comp->SetVisibility(true);
}

void AGrayboxGore::Gibs(const FVector& Pos, const FVector& Dir, int32 Count, float Speed)
{
	for (int32 i = 0; i < Count; ++i)
	{
		int32 Idx = -1;
		for (int32 Try = 0; Try < MAX_GIBS; ++Try)
		{
			int32 C = (NextGib + Try) % MAX_GIBS;
			if (!GibList[C].bActive) { Idx = C; NextGib = (C + 1) % MAX_GIBS; break; }
		}
		if (Idx < 0) return;
		FGib& G = GibList[Idx];
		G.bActive = true;
		G.Life = 8.f;
		G.Size = FMath::FRandRange(3.f, 10.f);
		G.Vel = (Dir * FMath::FRandRange(0.4f, 1.2f) + FMath::VRand() * 0.8f + FVector(0, 0, 0.6f)).GetSafeNormal() * FMath::FRandRange(150.f, 400.f) * Speed;
		G.AngVel = FMath::VRand() * 360.f;
		G.Comp->SetWorldLocation(Pos);
		G.Comp->SetWorldRotation(FRotator::ZeroRotator);
		G.Comp->SetWorldScale3D(FVector(G.Size * 0.01f));
		G.Comp->SetVisibility(true);
	}
}

void AGrayboxGore::Explosion(const FVector& Pos, float Radius)
{
	UPointLightComponent* L = NewObject<UPointLightComponent>(this);
	L->SetMobility(EComponentMobility::Movable);
	L->SetupAttachment(Root);
	L->RegisterComponent();
	AddInstanceComponent(L);
	L->SetWorldLocation(Pos + FVector(0, 0, 40.f));
	L->SetLightColor(FLinearColor(1.f, 0.55f, 0.2f));
	L->SetIntensity(28000.f);
	L->SetAttenuationRadius(Radius * 2.5f);
	L->SetCastShadows(false);
	Flashes.Add(FFlash{ L, 0.f, 0.45f, 28000.f });

	// dust burst
	for (int32 i = 0; i < 10; ++i)
	{
		int32 Idx = -1;
		for (int32 Try = 0; Try < MAX_GIBS; ++Try)
		{
			int32 C = (NextGib + Try) % MAX_GIBS;
			if (!GibList[C].bActive) { Idx = C; NextGib = (C + 1) % MAX_GIBS; break; }
		}
		if (Idx < 0) break;
		FGib& G = GibList[Idx];
		G.bActive = true;
		G.Life = 1.2f;
		G.Size = FMath::FRandRange(18.f, 38.f);
		G.Comp->SetMaterial(0, DustMat);
		G.Comp->SetStaticMesh(GB::SphereMesh());
		G.Vel = (FMath::VRand() + FVector(0, 0, 0.4f)).GetSafeNormal() * FMath::FRandRange(120.f, 380.f);
		G.AngVel = FVector::ZeroVector;
		G.Comp->SetWorldLocation(Pos + FVector(0, 0, 20.f));
		G.Comp->SetWorldScale3D(FVector(G.Size * 0.01f));
		G.Comp->SetVisibility(true);
	}

	// scorch + gibs
	SpawnSplat(Pos, FMath::Clamp(Radius * 0.35f, 60.f, 260.f), false, FVector::UpVector);
	StartPool(Pos, Radius * 0.5f);
	Gibs(Pos + FVector(0, 0, 30.f), FVector::UpVector, 14, 5.f);
}

void AGrayboxGore::WallHit(const FVector& Pos, const FVector& Normal)
{
	int32 Idx = -1;
	for (int32 Try = 0; Try < MAX_SPLATS; ++Try)
	{
		int32 C = (NextSplat + Try) % MAX_SPLATS;
		if (!Splats[C].bActive) { Idx = C; NextSplat = (C + 1) % MAX_SPLATS; break; }
	}
	if (Idx < 0) return;
	FSplat& S = Splats[Idx];
	S.bActive = true;
	S.Comp->SetMaterial(0, HoleMat);
	S.Comp->SetWorldLocation(Pos + Normal * 1.2f);
	S.Comp->SetWorldRotation(Normal.Rotation());
	S.Comp->SetWorldScale3D(FVector(0.07f, 0.07f, 0.01f));
	S.Comp->SetVisibility(true);
}

void AGrayboxGore::ClearAll()
{
	for (FDrop& D : Drops)
	{
		if (D.bActive) { D.bActive = false; if (D.Comp) D.Comp->SetVisibility(false); }
	}
	ActiveDrops = 0;
	for (FSplat& S : Splats)
	{
		if (S.bActive) { S.bActive = false; if (S.Comp) S.Comp->SetVisibility(false); }
	}
	for (FPool& P : Pools)
	{
		if (P.bActive) { P.bActive = false; if (P.Comp) P.Comp->SetVisibility(false); }
	}
	for (FGib& G : GibList)
	{
		if (G.bActive) { G.bActive = false; if (G.Comp) G.Comp->SetVisibility(false); }
	}
}

void AGrayboxGore::Tick(float DeltaSeconds)
{
	Super::Tick(DeltaSeconds);
	const float Dt = FMath::Min(DeltaSeconds, 0.05f);

	for (int32 i = 0; i < Drops.Num(); ++i)
	{
		FDrop& D = Drops[i];
		if (!D.bActive) continue;
		D.Age += Dt;
		D.Vel.Z -= 980.f * Dt;
		FVector P = D.Comp->GetComponentLocation() + D.Vel * Dt;
		if (P.Z <= 2.f || D.Age > 3.f)
		{
			if (P.Z <= 2.f && D.Age < 3.f)
			{
				SpawnSplat(FVector(P.X, P.Y, 0.f), FMath::FRandRange(9.f, 26.f) * D.Size, false, FVector::UpVector);
			}
			D.bActive = false;
			D.Comp->SetVisibility(false);
			ActiveDrops = FMath::Max(0, ActiveDrops - 1);
			continue;
		}
		D.Comp->SetWorldLocation(P);
	}

	for (FPool& P : Pools)
	{
		if (!P.bActive) continue;
		P.T = FMath::Min(P.T + Dt, P.Dur);
		float A = P.T / P.Dur;
		float S = FMath::Lerp(P.Size, P.Target, FMath::Sqrt(A));
		P.Comp->SetWorldScale3D(FVector(S * 0.01f, S * 0.01f, 0.010f));
	}

	for (FGib& G : GibList)
	{
		if (!G.bActive) continue;
		G.Life -= Dt;
		G.Vel.Z -= 980.f * Dt;
		FVector P = G.Comp->GetComponentLocation() + G.Vel * Dt;
		bool bDust = (G.Comp->GetStaticMesh() == GB::SphereMesh());
		if (P.Z < (bDust ? 18.f : G.Size * 0.5f))
		{
			if (bDust)
			{
				if (G.Life < 0.6f) { G.bActive = false; G.Comp->SetVisibility(false); continue; }
			}
			P.Z = bDust ? 18.f : G.Size * 0.5f;
			G.Vel.Z = bDust ? 20.f : -G.Vel.Z * 0.3f;
			G.Vel.X *= 0.6f; G.Vel.Y *= 0.6f;
		}
		if (G.Life <= 0.f)
		{
			G.bActive = false;
			G.Comp->SetVisibility(false);
			if (!bDust)
			{
				// restore cube mesh for next blood gib use
				G.Comp->SetStaticMesh(GB::CubeMesh());
				G.Comp->SetMaterial(0, GibMat);
			}
			continue;
		}
		G.Comp->SetWorldLocation(P);
		G.Comp->AddWorldRotation(FRotator(G.AngVel.X * Dt, G.AngVel.Y * Dt, G.AngVel.Z * Dt));
		if (bDust)
		{
			float T = FMath::Clamp(G.Life / 1.2f, 0.f, 1.f);
			G.Comp->SetWorldScale3D(FVector(G.Size * 0.01f * (1.6f - T * 0.6f)));
		}
	}

	for (int32 i = Flashes.Num() - 1; i >= 0; --i)
	{
		FFlash& F = Flashes[i];
		F.T += Dt;
		float A = FMath::Clamp(1.f - F.T / F.Dur, 0.f, 1.f);
		if (F.Light) F.Light->SetIntensity(F.Intensity * A);
		if (F.T >= F.Dur)
		{
			if (F.Light) { F.Light->DestroyComponent(); }
			Flashes.RemoveAt(i);
		}
	}
}
