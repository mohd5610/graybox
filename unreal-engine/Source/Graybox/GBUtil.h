#pragma once
#include "CoreMinimal.h"

class UStaticMesh;
class UStaticMeshComponent;
class UMaterialInstanceDynamic;
class AActor;
class USceneComponent;

namespace GB
{
	// Godot world (metres, Y up) -> Unreal (centimetres, Z up)
	inline FVector FromGodot(float X, float Y, float Z)
	{
		return FVector(X * 100.f, Z * 100.f, Y * 100.f);
	}
	// Godot local part space (metres, Y up, faces -Z) -> Unreal local (cm, faces +X)
	inline FVector LocalFromGodot(float X, float Y, float Z)
	{
		return FVector(-Z * 100.f, -X * 100.f, Y * 100.f);
	}

	UStaticMesh* CubeMesh();
	UStaticMesh* SphereMesh();
	UStaticMesh* CylinderMesh();
	UMaterialInstanceDynamic* ColorMat(UObject* Outer, FLinearColor Color, float Roughness = 0.85f);
	UStaticMeshComponent* AddBlock(AActor* Owner, USceneComponent* Parent, const FVector& Center, const FVector& SizeCm, FLinearColor Color, bool bCollide = true, const FRotator& Rot = FRotator::ZeroRotator, bool bMovable = false);
	UStaticMeshComponent* AddMesh(AActor* Owner, USceneComponent* Parent, UStaticMesh* Mesh, const FVector& Loc, const FRotator& Rot, const FVector& Scale, UMaterialInstanceDynamic* Mat, bool bCollide = false, bool bMovable = true);
}
