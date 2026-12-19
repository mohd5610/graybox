#include "GBArena.h"
#include "GBUtil.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/World.h"

AGrayboxArena::AGrayboxArena()
{
	PrimaryActorTick.bCanEverTick = false;
	Root = CreateDefaultSubobject<USceneComponent>(TEXT("Root"));
	SetRootComponent(Root);
}

void AGrayboxArena::Box(float GX, float GY, float GZ, float SX, float SY, float SZ, FLinearColor C, bool bCollide, FRotator Rot)
{
	// Godot metres -> Unreal cm. GX/GY horizontal, GZ up, sizes along godot x / up / z.
	FVector Center = GB::FromGodot(GX, GY, GZ);
	FVector Size(SX * 100.f, SZ * 100.f, SY * 100.f);
	GB::AddBlock(this, Root, Center, Size, C, bCollide, Rot);
	if (bCollide)
	{
		Colliders.Add(FBox(Center - Size * 0.5f, Center + Size * 0.5f));
	}
}

void AGrayboxArena::Build()
{
	Colliders.Reset();
	Ramps.Reset();

	const FLinearColor LIGHT(0.55f, 0.56f, 0.58f);
	const FLinearColor LIGHT_D(0.44f, 0.45f, 0.47f);
	const FLinearColor RED(0.56f, 0.14f, 0.13f);
	const FLinearColor RED_D(0.44f, 0.11f, 0.11f);
	const FLinearColor DARK(0.115f, 0.12f, 0.135f);
	const FLinearColor CAP(0.085f, 0.09f, 0.1f);

	// dark under-floor so nothing shows through the tiled arena floor
	GB::AddBlock(this, Root, FVector(0.f, 0.f, -35.f), FVector(HALF * 2.f + 400.f, HALF * 2.f + 400.f, 60.f), FLinearColor(0.05f, 0.05f, 0.055f), true);
	GB::AddBlock(this, Root, FVector(0.f, 0.f, -2.f), FVector(HALF * 2.f, HALF * 2.f, 4.f), FLinearColor(0.40f, 0.405f, 0.42f), true);
	// tile seams: a few light grout lines across the floor
	for (int32 i = -4; i <= 4; ++i)
	{
		GB::AddBlock(this, Root, FVector(i * 550.f, 0.f, 0.4f), FVector(8.f, HALF * 2.f, 0.8f), FLinearColor(0.30f, 0.305f, 0.325f), false);
		GB::AddBlock(this, Root, FVector(0.f, i * 550.f, 0.4f), FVector(HALF * 2.f, 8.f, 0.8f), FLinearColor(0.30f, 0.305f, 0.325f), false);
	}

	// walls (Godot HALF=22, WALL_H=9.5, WALL_T=1)
	const float WT = 100.f;
	GB::AddBlock(this, Root, FVector(HALF + WT * 0.5f, 0.f, WALL_H * 0.5f), FVector(WT, HALF * 2.f + WT * 2.f, WALL_H), DARK);
	GB::AddBlock(this, Root, FVector(-HALF - WT * 0.5f, 0.f, WALL_H * 0.5f), FVector(WT, HALF * 2.f + WT * 2.f, WALL_H), DARK);
	GB::AddBlock(this, Root, FVector(0.f, HALF + WT * 0.5f, WALL_H * 0.5f), FVector(HALF * 2.f + WT * 2.f, WT, WALL_H), DARK);
	GB::AddBlock(this, Root, FVector(0.f, -HALF - WT * 0.5f, WALL_H * 0.5f), FVector(HALF * 2.f + WT * 2.f, WT, WALL_H), DARK);
	// darker caps along the top
	GB::AddBlock(this, Root, FVector(HALF, 0.f, WALL_H + 12.f), FVector(WT + 30.f, HALF * 2.f + WT * 2.f, 24.f), CAP, false);
	GB::AddBlock(this, Root, FVector(-HALF, 0.f, WALL_H + 12.f), FVector(WT + 30.f, HALF * 2.f + WT * 2.f, 24.f), CAP, false);
	GB::AddBlock(this, Root, FVector(0.f, HALF, WALL_H + 12.f), FVector(HALF * 2.f + WT * 2.f, WT + 30.f, 24.f), CAP, false);
	GB::AddBlock(this, Root, FVector(0.f, -HALF, WALL_H + 12.f), FVector(HALF * 2.f + WT * 2.f, WT + 30.f, 24.f), CAP, false);

	// light grey concrete blocks (west side)
	Box(-14.5f, 1.1f, -4.0f, 5.0f, 2.2f, 3.2f, LIGHT);
	Box(-14.5f, 2.3f, -4.0f, 5.1f, 0.2f, 3.3f, LIGHT_D, false);
	Box(-8.6f, 0.75f, -7.4f, 2.6f, 1.5f, 2.6f, LIGHT_D);
	Box(-17.0f, 0.6f, 5.5f, 3.4f, 1.2f, 6.0f, LIGHT);
	Box(-2.5f, 0.55f, -15.5f, 7.0f, 1.1f, 1.0f, LIGHT_D);

	// red containers and crates (east side)
	Box(13.8f, 1.3f, 5.2f, 7.0f, 2.6f, 2.9f, RED);
	Box(13.8f, 2.65f, 5.2f, 7.1f, 0.12f, 3.0f, RED_D, false);
	Box(15.6f, 0.9f, -2.0f, 3.0f, 1.8f, 3.0f, RED_D);
	Box(8.2f, 0.5f, 12.6f, 1.5f, 1.0f, 1.5f, RED);
	Box(9.6f, 0.5f, 13.4f, 1.4f, 1.0f, 1.4f, RED_D);

	// centre cover
	Box(0.0f, 0.6f, 3.2f, 9.0f, 1.2f, 0.8f, LIGHT_D);
	Box(0.0f, 1.2f, 3.2f, 9.1f, 0.1f, 0.9f, LIGHT, false);
	Box(-4.0f, 0.45f, 10.5f, 1.8f, 0.9f, 1.8f, LIGHT_D);
	Box(4.4f, 0.45f, 9.3f, 1.8f, 0.9f, 1.8f, LIGHT);

	// corner pillars
	const FVector Pillars[4] = { FVector(-19.5f, 0.f, -19.5f), FVector(19.5f, 0.f, -19.5f), FVector(-19.5f, 0.f, 19.5f), FVector(19.5f, 0.f, 19.5f) };
	for (const FVector& P : Pillars)
	{
		Box(P.X, 3.0f, P.Z, 1.6f, 6.0f, 1.6f, FLinearColor(0.16f, 0.165f, 0.18f));
	}

	// helipad at godot (12.5, 0, -13)
	{
		FVector At = GB::FromGodot(12.5f, 0.f, -13.0f);
		UMaterialInstanceDynamic* PadMat = GB::ColorMat(this, FLinearColor(0.30f, 0.31f, 0.33f), 0.85f);
		GB::AddMesh(this, Root, GB::CylinderMesh(), At + FVector(0, 0, 3.5f), FRotator::ZeroRotator, FVector(8.4f, 8.4f, 0.06f), PadMat, false, false);
		UMaterialInstanceDynamic* RingMat = GB::ColorMat(this, FLinearColor(0.86f, 0.87f, 0.86f), 0.7f);
		GB::AddMesh(this, Root, GB::CylinderMesh(), At + FVector(0, 0, 5.5f), FRotator::ZeroRotator, FVector(7.6f, 7.6f, 0.02f), RingMat, false, false);
		FLinearColor White(0.88f, 0.89f, 0.88f);
		GB::AddBlock(this, Root, At + FVector(-95.f, 0.f, 7.5f), FVector(28.f, 220.f, 2.f), White, false);
		GB::AddBlock(this, Root, At + FVector(95.f, 0.f, 7.5f), FVector(28.f, 220.f, 2.f), White, false);
		GB::AddBlock(this, Root, At + FVector(0.f, 0.f, 7.5f), FVector(166.f, 28.f, 2.f), White, false);
	}

	// raised deck north-west with ramp down to the floor
	{
		const float DECK_H = 180.f;
		FVector Deck = GB::FromGodot(-17.0f, 0.f, -15.5f);
		GB::AddBlock(this, Root, Deck + FVector(0, 0, DECK_H * 0.5f), FVector(640.f, 640.f, DECK_H), FLinearColor(0.40f, 0.41f, 0.43f), true);
		Colliders.Add(FBox(Deck + FVector(-320.f, -320.f, 0.f), Deck + FVector(320.f, 320.f, DECK_H)));
		GB::AddBlock(this, Root, Deck + FVector(0, 0, DECK_H + 5.f), FVector(650.f, 650.f, 10.f), FLinearColor(0.30f, 0.31f, 0.33f), false);
		// low parapets
		GB::AddBlock(this, Root, Deck + FVector(-310.f, 0, DECK_H + 55.f), FVector(20.f, 640.f, 110.f), FLinearColor(0.30f, 0.31f, 0.33f), true);
		GB::AddBlock(this, Root, Deck + FVector(0, -310.f, DECK_H + 55.f), FVector(640.f, 20.f, 110.f), FLinearColor(0.30f, 0.31f, 0.33f), true);
		GB::AddBlock(this, Root, Deck + FVector(0, 310.f, DECK_H + 55.f), FVector(640.f, 20.f, 110.f), FLinearColor(0.30f, 0.31f, 0.33f), true);

		Ramps.Add(FRamp{ -1380.f, -880.f, -1700.f, -1400.f, DECK_H, 0.f });
		const float AngleRad = FMath::Atan2(DECK_H, 500.f); // rise 180 over run 500
		const float AngleDeg = FMath::RadiansToDegrees(AngleRad);
		const float Length = FMath::Sqrt(500.f * 500.f + DECK_H * DECK_H);
		FVector Mid = GB::FromGodot(-11.3f, 0.9f, -15.5f);
		// ramp box tilted so its +X end is lower, matching the analytic slope
		GB::AddBlock(this, Root, Mid + FVector(0, 0, -16.f * FMath::Cos(AngleRad)), FVector(Length, 300.f, 30.f), FLinearColor(0.44f, 0.45f, 0.47f), false, FRotator(-AngleDeg, 0.f, 0.f));
		// side rails trace the slope
		for (float Side : { 1.f, -1.f })
		{
			GB::AddBlock(this, Root, Mid + FVector(0, Side * 145.f, 50.f), FVector(Length, 10.f, 100.f), FLinearColor(0.28f, 0.29f, 0.31f), false, FRotator(-AngleDeg, 0.f, 0.f));
		}
		// walkable deck ramp collider approximated as a set of thin steps for player collision
		for (int32 s = 0; s < 10; ++s)
		{
			float T = (s + 0.5f) / 10.f;
			float X = FMath::Lerp(-1380.f, -880.f, T);
			float H = FMath::Lerp(DECK_H, 0.f, T);
			GB::AddBlock(this, Root, FVector(X, -1550.f, H * 0.5f), FVector(50.f, 300.f, H + 6.f), FLinearColor(0.44f, 0.45f, 0.47f), true);
		}
	}
}

FVector AGrayboxArena::ClampInside(const FVector& P) const
{
	return FVector(FMath::Clamp(P.X, -2100.f, 2100.f), FMath::Clamp(P.Y, -2100.f, 2100.f), P.Z);
}

bool AGrayboxArena::TraceWall(const FVector& From, const FVector& To) const
{
	if (!GetWorld()) return false;
	FHitResult Hit;
	FCollisionQueryParams Params;
	Params.bTraceComplex = false;
	return GetWorld()->LineTraceSingleByObjectType(Hit, From, To, FCollisionObjectQueryParams(ECC_WorldStatic), Params);
}
