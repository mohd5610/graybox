#include "GBUtil.h"
#include "Engine/StaticMesh.h"
#include "Components/StaticMeshComponent.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "Materials/MaterialInterface.h"
#include "GameFramework/Actor.h"

namespace
{
	UStaticMesh* LoadShape(const TCHAR* Path)
	{
		return LoadObject<UStaticMesh>(nullptr, Path);
	}
	UMaterialInterface* BaseMaterial()
	{
		return LoadObject<UMaterialInterface>(nullptr, TEXT("/Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial"));
	}
}

namespace GB
{
	UStaticMesh* CubeMesh() { static UStaticMesh* M = LoadShape(TEXT("/Engine/BasicShapes/Cube.Cube")); return M; }
	UStaticMesh* SphereMesh() { static UStaticMesh* M = LoadShape(TEXT("/Engine/BasicShapes/Sphere.Sphere")); return M; }
	UStaticMesh* CylinderMesh() { static UStaticMesh* M = LoadShape(TEXT("/Engine/BasicShapes/Cylinder.Cylinder")); return M; }

	UMaterialInstanceDynamic* ColorMat(UObject* Outer, FLinearColor Color, float Roughness)
	{
		UMaterialInterface* Base = BaseMaterial();
		if (!Base) return nullptr;
		UMaterialInstanceDynamic* MID = UMaterialInstanceDynamic::Create(Base, Outer);
		if (MID)
		{
			MID->SetVectorParameterValue(TEXT("Color"), Color);
		}
		return MID;
	}

	UStaticMeshComponent* AddBlock(AActor* Owner, USceneComponent* Parent, const FVector& Center, const FVector& SizeCm, FLinearColor Color, bool bCollide, const FRotator& Rot, bool bMovable)
	{
		UStaticMeshComponent* C = NewObject<UStaticMeshComponent>(Owner);
		C->SetStaticMesh(CubeMesh());
		C->SetMobility(bMovable ? EComponentMobility::Movable : EComponentMobility::Static);
		C->SetMaterial(0, ColorMat(Owner, Color));
		if (bCollide)
		{
			C->SetCollisionProfileName(TEXT("BlockAll"));
		}
		else
		{
			C->SetCollisionEnabled(ECollisionEnabled::NoCollision);
		}
		if (Parent)
		{
			C->SetupAttachment(Parent);
		}
		C->RegisterComponent();
		if (Owner)
		{
			Owner->AddInstanceComponent(C);
		}
		C->SetWorldLocation(Center);
		C->SetWorldRotation(Rot);
		C->SetWorldScale3D(SizeCm / 100.f);
		return C;
	}

	UStaticMeshComponent* AddMesh(AActor* Owner, USceneComponent* Parent, UStaticMesh* Mesh, const FVector& Loc, const FRotator& Rot, const FVector& Scale, UMaterialInstanceDynamic* Mat, bool bCollide, bool bMovable)
	{
		UStaticMeshComponent* C = NewObject<UStaticMeshComponent>(Owner);
		C->SetStaticMesh(Mesh);
		C->SetMobility(bMovable ? EComponentMobility::Movable : EComponentMobility::Static);
		if (Mat)
		{
			C->SetMaterial(0, Mat);
		}
		if (bCollide)
		{
			C->SetCollisionProfileName(TEXT("BlockAll"));
		}
		else
		{
			C->SetCollisionEnabled(ECollisionEnabled::NoCollision);
		}
		if (Parent)
		{
			C->SetupAttachment(Parent);
		}
		C->RegisterComponent();
		if (Owner)
		{
			Owner->AddInstanceComponent(C);
		}
		C->SetRelativeLocation(Loc);
		C->SetRelativeRotation(Rot);
		C->SetRelativeScale3D(Scale);
		return C;
	}
}
