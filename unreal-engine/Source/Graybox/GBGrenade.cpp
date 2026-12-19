#include "GBGrenade.h"
#include "GBUtil.h"
#include "GBGameMode.h"
#include "Components/StaticMeshComponent.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "Engine/World.h"

AGrayboxGrenade::AGrayboxGrenade()
{
	PrimaryActorTick.bCanEverTick = true;
	Ball = CreateDefaultSubobject<UStaticMeshComponent>(TEXT("Ball"));
	SetRootComponent(Ball);
	Ball->SetMobility(EComponentMobility::Movable);
	Ball->SetCollisionObjectType(ECC_PhysicsBody);
	Ball->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
	Ball->SetCollisionResponseToAllChannels(ECR_Block);
	Ball->SetSimulatePhysics(false);
}

void AGrayboxGrenade::BeginPlay()
{
	Super::BeginPlay();
	Ball->SetStaticMesh(GB::SphereMesh());
	Ball->SetMaterial(0, GB::ColorMat(this, FLinearColor(0.18f, 0.22f, 0.16f), 0.6f));
	Ball->SetWorldScale3D(FVector(0.072f));
}

void AGrayboxGrenade::Init(const FVector& Pos, const FVector& Vel)
{
	SetActorLocation(Pos);
	Ball->SetSimulatePhysics(true);
	Ball->SetMassOverrideInKg(NAME_None, 0.4f, true);
	Ball->SetPhysicsLinearVelocity(Vel);
	Ball->SetPhysicsAngularVelocityInDegrees(FVector(-380.f, 0.f, 120.f));
	Ball->SetLinearDamping(0.05f);
	Ball->SetAngularDamping(1.5f);
	Fuse = 2.5f;
}

void AGrayboxGrenade::Tick(float DeltaSeconds)
{
	Super::Tick(DeltaSeconds);
	if (bExploded) return;
	Fuse -= DeltaSeconds;
	if (Fuse <= 0.f)
	{
		bExploded = true;
		const FVector Pos = GetActorLocation();
		if (AGrayboxGameMode* GM = Cast<AGrayboxGameMode>(GetWorld()->GetAuthGameMode()))
		{
			GM->ExplodeAt(Pos, 600.f, 1.f);
		}
		Destroy();
	}
}
