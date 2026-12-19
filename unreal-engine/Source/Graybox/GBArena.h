#pragma once
#include "CoreMinimal.h"
#include "GameFramework/Actor.h"
#include "GBArena.generated.h"

UCLASS()
class GRAYBOX_API AGrayboxArena : public AActor
{
	GENERATED_BODY()
public:
	AGrayboxArena();

	static constexpr float HALF = 2200.f;      // cm (22 m)
	static constexpr float WALL_H = 950.f;

	void Build();

	// axis-aligned solid bounds used by the soldier/people logic
	TArray<FBox> Colliders;
	// sloped walkable surfaces (deck ramp): x range, y range, height at x0 / x1
	struct FRamp { float X0, X1, Y0, Y1, H0, H1; };
	TArray<FRamp> Ramps;

	FVector ClampInside(const FVector& P) const;
	bool TraceWall(const FVector& From, const FVector& To) const;

private:
	UPROPERTY()
	TObjectPtr<USceneComponent> Root;

	void Box(float GX, float GY, float GZ, float SX, float SY, float SZ, FLinearColor C, bool bCollide = true, FRotator Rot = FRotator::ZeroRotator);
};
