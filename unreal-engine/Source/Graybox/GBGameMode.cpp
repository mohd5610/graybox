#include "GBGameMode.h"
#include "GBArena.h"
#include "GBGore.h"
#include "GBPerson.h"
#include "GBCharacter.h"
#include "GBHUD.h"
#include "GBUtil.h"
#include "EngineUtils.h"
#include "Engine/StaticMeshActor.h"
#include "GameFramework/PlayerController.h"
#include "GameFramework/Character.h"
#include "GameFramework/PlayerStart.h"
#include "Kismet/GameplayStatics.h"
#include "Components/StaticMeshComponent.h"
#include "Misc/CommandLine.h"
#include "Misc/Parse.h"

AGrayboxGameMode::AGrayboxGameMode()
{
	DefaultPawnClass = AGrayboxCharacter::StaticClass();
	HUDClass = AGrayboxHUD::StaticClass();
	PrimaryActorTick.bCanEverTick = true;
}

void AGrayboxGameMode::CleanupTemplateActors()
{
	UWorld* World = GetWorld();
	if (!World) return;

	// drop the third-person template geometry so only the graybox arena remains
	TArray<AActor*> ToDestroy;
	for (TActorIterator<AStaticMeshActor> It(World); It; ++It)
	{
		ToDestroy.Add(*It);
	}
	for (TActorIterator<ACharacter> It(World); It; ++It)
	{
		if (!It->IsA(AGrayboxCharacter::StaticClass()))
		{
			ToDestroy.Add(*It);
		}
	}
	for (AActor* A : ToDestroy)
	{
		if (A) A->Destroy();
	}
}

void AGrayboxGameMode::BeginPlay()
{
	Super::BeginPlay();

	CleanupTemplateActors();

	bGBTest = FParse::Param(FCommandLine::Get(), TEXT("GBTest"));
	Arena = GetWorld()->SpawnActor<AGrayboxArena>(AGrayboxArena::StaticClass(), FVector::ZeroVector, FRotator::ZeroRotator);
	if (Arena) Arena->Build();

	Gore = GetWorld()->SpawnActor<AGrayboxGore>(AGrayboxGore::StaticClass(), FVector::ZeroVector, FRotator::ZeroRotator);

	// place the player near the south edge looking into the arena
	if (APlayerController* PC = UGameplayStatics::GetPlayerController(this, 0))
	{
		if (APawn* Pawn = PC->GetPawn())
		{
			Pawn->SetActorLocation(FVector(0.f, 780.f, 110.f), false, nullptr, ETeleportType::TeleportPhysics);
			PC->SetControlRotation(FRotator(0.f, -90.f, 0.f));
			PC->SetInputMode(FInputModeGameOnly());
			PC->bShowMouseCursor = false;
		}
	}

	// the five starting people from the Godot sandbox mode
	const FVector2D StartPos[5] = { {-550, 50}, {-280, -150}, {0, -50}, {280, -150}, {420, 280} };
	for (int32 i = 0; i < 5; ++i)
	{
		SpawnPerson(FVector(StartPos[i].X, StartPos[i].Y, 0.f), true, FLinearColor(0.5f, 0.51f, 0.54f), FMath::FRandRange(0.f, 360.f));
	}
}

AGrayboxPerson* AGrayboxGameMode::SpawnPerson(const FVector& Pos, bool bAI, const FLinearColor& Tint, float Yaw)
{
	FActorSpawnParameters Params;
	Params.SpawnCollisionHandlingOverride = ESpawnActorCollisionHandlingMethod::AlwaysSpawn;
	AGrayboxPerson* P = GetWorld()->SpawnActor<AGrayboxPerson>(AGrayboxPerson::StaticClass(), Pos, FRotator(0.f, Yaw, 0.f), Params);
	if (P)
	{
		P->InitPerson(++SpawnCounter, bAI, Tint);
		People.Add(P);
	}
	return P;
}

void AGrayboxGameMode::SpawnPersonInFront(AGrayboxCharacter* Player)
{
	if (!Player) return;
	FVector Forward = Player->GetControlRotation().Vector();
	Forward.Z = 0.f;
	Forward = Forward.GetSafeNormal();
	FVector Pos = Player->GetActorLocation() + Forward * 240.f;
	Pos.X = FMath::Clamp(Pos.X, -1900.f, 1900.f);
	Pos.Y = FMath::Clamp(Pos.Y, -1900.f, 1900.f);
	Pos.Z = 0.f;
	SpawnPerson(Pos, true, FLinearColor(0.5f, 0.51f, 0.54f), FMath::FRandRange(0.f, 360.f));
}

void AGrayboxGameMode::ClearPeople()
{
	for (TWeakObjectPtr<AGrayboxPerson>& P : People)
	{
		if (P.IsValid()) P->Destroy();
	}
	People.Reset();
}

void AGrayboxGameMode::NotifyPersonDied(AGrayboxPerson* Person, const FString& Reason)
{
	AddFeed(Reason);
	ReportShot(Person ? Person->GetChest() : FVector::ZeroVector, Person ? Person->GetChest() : FVector::ZeroVector);
}

void AGrayboxGameMode::ReportShot(const FVector& From, const FVector& To)
{
	for (TWeakObjectPtr<AGrayboxPerson>& P : People)
	{
		if (P.IsValid() && !P->IsDead() && !P->IsPhysical())
		{
			P->OnNoise(From, 22.f, true);
		}
	}
}

void AGrayboxGameMode::ExplodeAt(const FVector& Pos, float Radius, float Power)
{
	if (Gore) Gore->Explosion(Pos, Radius);
	TArray<TWeakObjectPtr<AGrayboxPerson>> Copy = People;
	for (TWeakObjectPtr<AGrayboxPerson>& P : Copy)
	{
		if (P.IsValid())
		{
			P->Blast(Pos, Radius + 150.f, Power);
		}
	}
	ReportShot(Pos, Pos);
}

void AGrayboxGameMode::AddFeed(const FString& Text, const FString& Sub)
{
	Feed.Add(FFeed{ Text, Sub, WorldTime });
	if (Feed.Num() > 6) Feed.RemoveAt(0);
}

void AGrayboxGameMode::NotifyShotHit(bool bKill)
{
	HitMarkerT = 0.12f;
	if (bKill) KillMarkerT = 0.45f;
}

void AGrayboxGameMode::Tick(float DeltaSeconds)
{
	Super::Tick(DeltaSeconds);
	WorldTime += DeltaSeconds;
	HitMarkerT = FMath::Max(0.f, HitMarkerT - DeltaSeconds);
	KillMarkerT = FMath::Max(0.f, KillMarkerT - DeltaSeconds);
	for (int32 i = People.Num() - 1; i >= 0; --i)
	{
		if (!People[i].IsValid()) People.RemoveAt(i);
	}

	if (bGBTest)
	{
		TestT += DeltaSeconds;
		if (TestStage == 0 && TestT > 0.5f)
		{
			// spawn in the open in front of the player, then exercise damage paths
			TestPerson = SpawnPerson(FVector(0.f, 300.f, 0.f), false, FLinearColor(0.5f, 0.51f, 0.54f), 0.f);
			UE_LOG(LogTemp, Display, TEXT("GBTEST spawn people=%d person=%d"), People.Num(), TestPerson.IsValid() ? 1 : 0);
			TestStage = 1;
		}
		else if (TestStage == 1 && TestT > 1.2f)
		{
			if (AGrayboxPerson* P = TestPerson.Get())
			{
				// one torso hit should wound, not kill
				P->TakeHit(1, P->GetChest(), FVector(-1.f, 0.f, 0.f), 30.f);
				UE_LOG(LogTemp, Display, TEXT("GBTEST torso hit alive=%d physical=%d"), P->IsDead() ? 0 : 1, P->IsPhysical() ? 1 : 0);
			}
			TestStage = 2;
		}
		else if (TestStage == 2 && TestT > 1.8f)
		{
			if (AGrayboxPerson* P = TestPerson.Get())
			{
				// two more torso hits should knock them down (ragdoll), still alive
				P->TakeHit(1, P->GetChest(), FVector(-1.f, 0.f, 0.f), 30.f);
				P->TakeHit(1, P->GetChest(), FVector(-1.f, 0.f, 0.f), 30.f);
				UE_LOG(LogTemp, Display, TEXT("GBTEST torso combo alive=%d physical=%d"), P->IsDead() ? 0 : 1, P->IsPhysical() ? 1 : 0);
			}
			TestStage = 3;
		}
		else if (TestStage == 3 && TestT > 2.6f)
		{
			if (AGrayboxPerson* P = TestPerson.Get())
			{
				// headshot: decapitation + death
				P->TakeHit(2, P->GetChest() + FVector(0, 0, 45.f), FVector(-1.f, 0.f, 0.f), 30.f);
				UE_LOG(LogTemp, Display, TEXT("GBTEST headshot dead=%d reason=%s goreDrops=%d"), P->IsDead() ? 1 : 0, *P->DeathReason, Gore ? Gore->DropCount() : -1);
			}
			TestStage = 4;
		}
		else if (TestStage == 4 && TestT > 3.6f)
		{
			// grenade blast on a fresh person
			AGrayboxPerson* P2 = SpawnPerson(FVector(300.f, 100.f, 0.f), false, FLinearColor(0.5f, 0.51f, 0.54f), 0.f);
			if (P2)
			{
				ExplodeAt(FVector(330.f, 100.f, 20.f), 600.f, 1.f);
				UE_LOG(LogTemp, Display, TEXT("GBTEST blast dead=%d reason=%s aliveCount=%d"), P2->IsDead() ? 1 : 0, *P2->DeathReason, People.Num());
			}
			TestStage = 5;
		}
		else if (TestStage == 5 && TestT > 4.5f)
		{
			// aim the player at a fresh person and fire a rifle round through the real hitscan path
			if (APlayerController* PC = UGameplayStatics::GetPlayerController(this, 0))
			{
				if (AGrayboxCharacter* Ch = Cast<AGrayboxCharacter>(PC->GetPawn()))
				{
					TestPerson = SpawnPerson(FVector(0.f, 420.f, 0.f), false, FLinearColor(0.5f, 0.51f, 0.54f), 90.f);
					if (AGrayboxPerson* P = TestPerson.Get())
					{
						const FVector CamLoc = PC->PlayerCameraManager ? PC->PlayerCameraManager->GetCameraLocation() : Ch->GetActorLocation() + FVector(0, 0, 72.f);
						const FVector Target = P->GetChest();
						PC->SetControlRotation((Target - CamLoc).Rotation());
						const int32 BeforeAmmo = Ch->GetAmmo(0);
						Ch->DebugFireOnce();
						UE_LOG(LogTemp, Display, TEXT("GBTEST fire ammo %d -> %d drops=%d alive=%d"), BeforeAmmo, Ch->GetAmmo(0), Gore ? Gore->DropCount() : -1, 1 - (P->IsDead() ? 1 : 0));
					}
				}
			}
			TestStage = 6;
		}
		else if (TestStage == 6 && TestT > 5.5f)
		{
			UE_LOG(LogTemp, Display, TEXT("GBTEST DONE"));
			TestStage = 7;
			FGenericPlatformMisc::RequestExit(false);
		}
	}
}
