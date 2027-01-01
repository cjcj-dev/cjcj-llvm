//===-- GCBarrierLowering.cpp - Cangjie Barrier Lowering ------------------===//
//
// Copyright (c) Huawei Technologies Co., Ltd. 2025. All rights reserved.
// This source file is part of the Cangjie project, licensed under Apache-2.0
// with Runtime Library Exception.
//
// See https://cangjie-lang.cn/pages/LICENSE for license information.
//
//===----------------------------------------------------------------------===//
//
// This file implements the lowering for the cangjie barrier mechanism.
//
//===----------------------------------------------------------------------===//

#include "CJGCState.h"
#include "llvm/ADT/DenseMap.h"
#include "llvm/ADT/MapVector.h"
#include "llvm/ADT/SmallPtrSet.h"
#include "llvm/Analysis/LoopInfo.h"
#include "llvm/Analysis/ValueTracking.h"
#include "llvm/CodeGen/Analysis.h"
#include "llvm/CodeGen/CangjieRuntimeLayout.h"
#include "llvm/CodeGen/Passes.h"
#include "llvm/IR/CFG.h"
#include "llvm/IR/CJIntrinsics.h"
#include "llvm/IR/Constants.h"
#include "llvm/IR/Dominators.h"
#include "llvm/IR/IRBuilder.h"
#include "llvm/IR/InlineAsm.h"
#include "llvm/IR/InstIterator.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/MDBuilder.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/PatternMatch.h"
#include "llvm/IR/SafepointIRVerifier.h"
#include "llvm/IR/Statepoint.h"
#include "llvm/IR/CJStructTypeGCInfo.h"
#include "llvm/InitializePasses.h"
#include "llvm/MC/MCContext.h"
#include "llvm/Support/AtomicOrdering.h"
#include "llvm/Support/CommandLine.h"
#include "llvm/Support/ErrorHandling.h"
#include "llvm/Transforms/Utils/BasicBlockUtils.h"
#include "llvm/Transforms/Utils/Cloning.h"
#include "llvm/Transforms/Utils/Local.h"
#include "llvm/Transforms/Utils/LoopUtils.h"
#include "llvm/Transforms/Utils/ModuleUtils.h"
#include "llvm/Transforms/Utils/SSAUpdater.h"

#include <optional>
#include <unordered_map>

using namespace llvm;
using namespace cangjie;
namespace {
constexpr unsigned CIT_TYPE = CangjieRuntimeLayout::TypeInfo::typeIndex;
constexpr unsigned CIT_SIZE = CangjieRuntimeLayout::TypeInfo::instanceSizeIndex;
// The superclass, or the component type of an array.
constexpr unsigned CIT_SUPER =
    CangjieRuntimeLayout::TypeInfo::superTypeInfoIndex;
constexpr int TK_CLASS = 0;
constexpr int TK_GENERIC = -1;
constexpr int TK_GENERIC_CUSTOM = -2;
static bool isCangjieNewObjFunction(StringRef Name) {
  return Name == "CJ_MCC_NewObject";
}
}


#define DEBUG_TYPE "cj-barrier-lowering"

static cl::opt<bool> EnableTaggedPointer("enable-tagged-pointer",
                                         cl::init(true), cl::Hidden);
static cl::opt<bool> CJFixedLoadShift(
    "cj-fixed-load-shift", cl::init(true), cl::Hidden,
    cl::desc("Use fixed 16-bit colored pointer shift on 64-bit targets"));
static cl::opt<bool> CJBarrierDomainReuse(
    "cj-barrier-domain-reuse", cl::init(true), cl::Hidden,
    cl::desc("Reuse a dominating slot-domain decision for the same object"));
static cl::opt<bool> CJUntrustedNonNullHeap(
    "cj-untrusted-nonnull-heap", cl::init(true), cl::Hidden,
    cl::desc("Allow heap-domain propagation through !untrusted_ref reads after dominating non-null checks"));
static cl::opt<bool> CJOutlineStoreBarrierMedium(
    "cj-outline-store-barrier-medium", cl::init(true), cl::Hidden,
    cl::desc("Outline ZGC write-barrier buffer append + slow call into one module helper"));
static cl::opt<bool> CJSkipFastPathInMinSize(
    "cj-skip-fast-path-in-minsize", cl::init(true), cl::Hidden,
    cl::desc("Use compact runtime accessors instead of inline barrier fast paths in minsize functions"));
static cl::opt<bool> CJSkipFastPathInColdBlocks(
    "cj-skip-fast-path-in-cold-blocks", cl::init(true), cl::Hidden,
    cl::desc("Use compact runtime accessors instead of inline barrier fast paths in cold functions and unreachable-terminated cold blocks"));
static cl::opt<unsigned> CJNonLoopBarrierThreshold(
    "cj-nonloop-barrier-threshold", cl::init(0), cl::Hidden,
    cl::desc("Use compact runtime accessors for non-loop ref barriers when a function has at least N non-elided non-loop barriers (0 disables)"));

namespace llvm {
extern cl::opt<bool> CangjieJIT;
extern cl::opt<bool> DisableGCSupport;
extern cl::opt<bool> EnableSafepointOnly;
extern cl::opt<bool> EnableSafepointOutline;
} // namespace llvm

namespace {
constexpr StringRef SafepointStub = "CJ_Safepoint_Stub";
// The runtime publishes every ZGC virtual reservation (ZMaxVirtualReservations=100).
// This table defines the heap-slot-domain ABI; query only the live entries.
constexpr unsigned kCjHeapRangeCap = 100;

// ZGC non-nmethod barriers use the current thread, never patched nmethod masks.
// Fixed 64-bit target ABI matching runtime/src/Heap/z/zThreadLocalDataABI.hpp,
// where the runtime statically asserts these offsets against its layouts.
// Do not use the compiler host's layout: both x86_64 and AArch64 targets use
// this table. Unlike HotSpot's Thread, an M:N carrier points to the logical
// thread's inline GC data. Preserve that one indirection
// (ZGC zThreadLocalData.hpp:115-133).
namespace ThreadGCDataABI {
constexpr uint64_t GCDataPointer = 96;
constexpr uint64_t LoadBadMask = 8;
constexpr uint64_t MarkBadMask = 16;
constexpr uint64_t StoreGoodMask = 24;
constexpr uint64_t StoreBadMask = 32;
constexpr uint64_t StoreBarrierBuffer = 40;
} // namespace ThreadGCDataABI

// runtime/src/Heap/z/zStoreBarrierBuffer.hpp declares 32 entries, two
// uintptr_t colors, the platform mutex, and 32 base pointers before current.
// The LP64 cursor is 784 + sizeof(std::mutex); the other offsets precede
// the mutex or are relative to an entry.
namespace StoreBarrierBufferABI {
constexpr uint64_t Buffer = 0;
constexpr uint64_t EntrySize = 16;
constexpr uint64_t EntryP = 0;
constexpr uint64_t EntryPrev = 8;

static std::optional<uint64_t> getCurrentOffset(const Module &M) {
  const Triple TT(M.getTargetTriple());
  const DataLayout &DL = M.getDataLayout();
  if (DL.getPointerSizeInBits(0) != 64 || DL.getPointerSizeInBits(1) != 64)
    return std::nullopt;
  if (TT.isOSLinux() && TT.getEnvironment() == Triple::GNU) {
    if (TT.getArch() == Triple::x86_64)
      return 824; // glibc: 40-byte mutex
    if (TT.getArch() == Triple::aarch64)
      return 832; // glibc: 48-byte mutex
  }
  if (TT.getArch() == Triple::aarch64 && TT.isMacOSX())
    return 848; // Darwin: 64-byte mutex
  return std::nullopt;
}
} // namespace StoreBarrierBufferABI

static Value *threadGCField(IRBuilder<> &B, Value *Base, uint64_t Offset,
                            Type *FieldTy) {
  Value *Bytes = B.CreateBitCast(Base, PointerType::get(B.getInt8Ty(), 0));
  Value *Address = B.CreateGEP(B.getInt8Ty(), Bytes, B.getInt64(Offset));
  return B.CreateBitCast(Address, FieldTy->getPointerTo());
}

static bool hasNativeStubTransition(const CallBase &CB) {
  const Function *Callee = CB.getCalledFunction();
  return CB.hasFnAttr("cj2c") ||
         (Callee && Callee->isCangjieNativeStub(*CB.getFunction()));
}

static void modelGCStateAtCalls(Function &F) {
  for (BasicBlock &BB : F) {
    for (Instruction &I : make_early_inc_range(BB)) {
      auto *CB = dyn_cast<CallBase>(&I);
      if (!CB || CB->isInlineAsm() || CB->getIntrinsicID() ||
          (CB->hasFnAttr("gc-leaf-function") && !hasNativeStubTransition(*CB)) ||
          CB->getOperandBundle(CJGCStateBundle))
        continue;
      // The declaration describes ordinary program memory. Even a readnone
      // callee can switch carriers. The bundle models the additional effect
      // at this call site, on normal and exceptional return alike.
      auto *New = CallBase::Create(
          CB, OperandBundleDef(CJGCStateBundle, ArrayRef<Value *>()), CB);
      for (auto A : {Attribute::ReadNone, Attribute::ReadOnly,
                     Attribute::WriteOnly,
                     Attribute::Speculatable})
        New->removeFnAttr(A);
      New->copyMetadata(*CB);
      New->takeName(CB);
      CB->replaceAllUsesWith(New);
      CB->eraseFromParent();
    }
  }
}

static Value *loadThreadGCData(IRBuilder<> &B, Module *M) {
  // The carrier register can change at a managed call or native transition.
  // Use the explicit target-lowered intrinsic (lowered to a pseudo with real
  // R15/X28 use, mayLoad, and hasSideEffects) rather than proxy inline asm.
  return B.CreateIntrinsic(Intrinsic::cj_get_thread_gc_data, {}, {}, nullptr,
                           "cj.gcdata");
}

// ZGC zAddress.hpp: all 64-bit targets use a fixed 16-bit metadata shift
// (ZAddressOffsetBits <= 44, addr << 16 < 2^60). Fail-closed ABI seal
// g_cjFixedLoadShift16 prevents fixed-shift objects from linking against an
// older runtime whose shift varies across remap phases.
constexpr uint64_t ZPointerFixedAddressShift = 16;

static bool useFixedLoadShift(const Module *M) {
  return CJFixedLoadShift && !CangjieJIT &&
         M->getDataLayout().getPointerSizeInBits(1) == 64;
}

static void emitFixedLoadShiftSeal(Module *M) {
  if (!useFixedLoadShift(M))
    return;
  LLVMContext &C = M->getContext();
  Type *I32 = Type::getInt32Ty(C);
  // Match g_cjLoadShift's external declaration rules across ELF, Mach-O, and
  // Windows COFF (DefaultStorageClass for runtime data exports).
  Constant *SealConst = M->getOrInsertGlobal("g_cjFixedLoadShift16", I32);
  auto *SealGV = dyn_cast<GlobalVariable>(SealConst->stripPointerCasts());
  constexpr StringRef AnchorName = "__cj.fixed_load_shift_16.abi";
  if (M->getGlobalVariable(AnchorName, /*AllowInternal=*/true))
    return;
  auto *Anchor = new GlobalVariable(
      *M, SealConst->getType(), /*isConstant=*/true,
      GlobalValue::InternalLinkage, SealConst, AnchorName);
  Anchor->setUnnamedAddr(GlobalValue::UnnamedAddr::Global);
  Anchor->setAlignment(Align(M->getDataLayout().getPointerSize(0)));
  SmallVector<GlobalValue *, 2> Used;
  if (SealGV)
    Used.push_back(SealGV);
  Used.push_back(Anchor);
  // Pin in @llvm.used (SHF_GNU_RETAIN on ELF, .no_dead_strip on Mach-O,
  // /INCLUDE on COFF) so linker --gc-sections / dead-strip never drops the seal.
  appendToUsed(*M, Used);
}

static Value *loadThreadMaskTyped(IRBuilder<> &B, Value *Data, uint64_t Offset,
                                  Type *MaskTy, StringRef Name) {
  return B.CreateLoad(MaskTy, threadGCField(B, Data, Offset, MaskTy), Name);
}

static Value *loadThreadMask(IRBuilder<> &B, Value *Data,
                             uint64_t Offset, StringRef Name) {
  return loadThreadMaskTyped(B, Data, Offset, B.getInt64Ty(), Name);
}

static unsigned storeStrength(const CallInst *CI) {
  if (CI->arg_size() == 4)
    if (const auto *S = dyn_cast<ConstantInt>(CI->getArgOperand(GCWriteRef::Strength)))
      return S->getZExtValue();
  return GCWriteRef::Unknown;
}

// Heap slot-domain test: exists i < g_cjHeapRangeCount with
// g_cjHeapRangeStart[i] <= Place < g_cjHeapRangeEnd[i].
//
// The runtime publisher (runtime/src/Heap/z/zAddress.cpp
// ZAddress::PublishCompilerHeapRanges) clears all kCjHeapRangeCap entries
// before it publishes the live count and entries, and the entries start out
// zero-initialized, so every entry at or beyond the live count is the empty
// range [0, 0). Entry 0 is therefore tested without the count: it is empty
// when the count is 0 and is the first live reservation otherwise. Only a miss
// loads the count, keeps the capacity trap and scans entries 1..count-1. The
// result is the same predicate the counted loop computed; the common heap
// hit no longer pays for the count load, the capacity test or the loop.
// This relies on the completed startup publication: RegionManager constructs
// the reservation table before mutators start, with no later production
// republication. It is not a predicate for concurrent table replacement.
// Cold miss path shared by every slot-domain site in the module: load the live
// count, trap unless count <= kCjHeapRangeCap, then scan entries 1..count-1.
// It is a native helper with no GC strategy: it never allocates, polls or
// unwinds, so its call is a gc-leaf-function call. PlaceSafepoints and
// RewriteStatepoints have already run (TargetPassConfig::addISelPasses), the
// call is not an epoch boundary (isEpochBoundary) and modelGCStateAtCalls
// skips it. The native helper preserves the dedicated thread register.
constexpr StringRef HeapRangeScanSlowName = "__cj_heap_range_scan_slow";

static Function *getHeapRangeScanSlow(Module *M, const Function &Caller) {
  LLVMContext &C = M->getContext();
  Type *I64 = Type::getInt64Ty(C);
  auto *FTy = FunctionType::get(Type::getInt1Ty(C), {I64}, false);
  if (Function *F = M->getFunction(HeapRangeScanSlowName))
    if (F->hasLocalLinkage() && !F->isDeclaration() &&
        F->getFunctionType() == FTy)
      return F;
  Function *F = Function::Create(FTy, GlobalValue::InternalLinkage,
                                 HeapRangeScanSlowName, M);
  const Triple TT(M->getTargetTriple());
  if (TT.isOSLinux() && TT.getArch() == Triple::x86_64) {
    // The internal scan has one integer argument and result. Keep both in
    // the accumulator and preserve live caller registers on the rare miss.
    F->setCallingConv(CallingConv::X86_RegCall);
    F->addFnAttr("no_caller_saved_registers");
  }
  F->setUnnamedAddr(GlobalValue::UnnamedAddr::Global);
  F->addFnAttr(Attribute::NoInline);
  F->addFnAttr(Attribute::Cold);
  F->addFnAttr(Attribute::NoUnwind);
  F->addFnAttr(Attribute::OptimizeForSize);
  F->addFnAttr("gc-leaf-function");
  for (StringRef Key : {"target-cpu", "target-features", "frame-pointer"})
    if (Caller.hasFnAttribute(Key))
      F->addFnAttr(Caller.getFnAttribute(Key));
  if (Caller.hasFnAttribute(Attribute::UWTable))
    F->addFnAttr(Caller.getFnAttribute(Attribute::UWTable));

  ArrayType *ArrTy = ArrayType::get(I64, kCjHeapRangeCap);
  Constant *Starts = M->getOrInsertGlobal("g_cjHeapRangeStart", ArrTy);
  Constant *Ends = M->getOrInsertGlobal("g_cjHeapRangeEnd", ArrTy);
  Argument *Place = F->getArg(0);
  Place->setName("place");
  BasicBlock *Entry = BasicBlock::Create(C, "entry", F);
  BasicBlock *Invalid = BasicBlock::Create(C, "invalid", F);
  BasicBlock *Check = BasicBlock::Create(C, "check", F);
  BasicBlock *Loop = BasicBlock::Create(C, "loop", F);
  BasicBlock *Next = BasicBlock::Create(C, "next", F);
  BasicBlock *Hit = BasicBlock::Create(C, "hit", F);
  BasicBlock *Miss = BasicBlock::Create(C, "miss", F);
  IRBuilder<> B(Entry);
  Value *Count =
      B.CreateLoad(I64, M->getOrInsertGlobal("g_cjHeapRangeCount", I64), "n");
  B.CreateCondBr(B.CreateICmpULE(Count, B.getInt64(kCjHeapRangeCap),
                                 "count.valid"),
                 Check, Invalid);

  B.SetInsertPoint(Invalid);
  B.CreateCall(Intrinsic::getOrInsertDeclaration(M, Intrinsic::trap));
  B.CreateUnreachable();

  // Entry 0 has been tested inline; the remaining live entries are 1..count-1.
  B.SetInsertPoint(Check);
  B.CreateCondBr(B.CreateICmpUGT(Count, B.getInt64(1)), Loop, Miss);

  B.SetInsertPoint(Loop);
  PHINode *Index = B.CreatePHI(I64, 2, "index");
  Index->addIncoming(B.getInt64(1), Check);
  Value *Start = B.CreateLoad(
      I64, B.CreateInBoundsGEP(ArrTy, Starts, {B.getInt64(0), Index}, "sp"),
      "start");
  Value *End = B.CreateLoad(
      I64, B.CreateInBoundsGEP(ArrTy, Ends, {B.getInt64(0), Index}, "ep"),
      "end");
  B.CreateCondBr(B.CreateAnd(B.CreateICmpUGE(Place, Start),
                             B.CreateICmpULT(Place, End), "in.range"),
                 Hit, Next);

  B.SetInsertPoint(Next);
  Value *NextIndex = B.CreateAdd(Index, B.getInt64(1), "next.index");
  Index->addIncoming(NextIndex, Next);
  B.CreateCondBr(B.CreateICmpULT(NextIndex, Count), Loop, Miss);

  B.SetInsertPoint(Hit);
  B.CreateRet(B.getTrue());
  B.SetInsertPoint(Miss);
  B.CreateRet(B.getFalse());
  return F;
}

static Value *loadFirstHeapBound(IRBuilder<> &B, Module *M, StringRef TableName,
                                 const Twine &Name = "") {
  auto *Ty = ArrayType::get(B.getInt64Ty(), kCjHeapRangeCap);
  Constant *Table = M->getOrInsertGlobal(TableName, Ty);
  Value *Zero = B.getInt64(0);
  return B.CreateLoad(B.getInt64Ty(),
                      B.CreateInBoundsGEP(Ty, Table, {Zero, Zero}), Name);
}

struct FirstReservation {
  Value *Start = nullptr;
  Value *Size = nullptr;
};

static Value *emitReservedHeapSlot(IRBuilder<> &Builder, Module *M, Value *PlaceI,
                                   const Twine &Name,
                                   bool CompareBounds = false,
                                   Value *InteriorHit = nullptr,
                                   FirstReservation Range = {}) {
  LLVMContext &C = M->getContext();

  // Keep the decision at this helper's original read/store call sites.
  BasicBlock *Entry = Builder.GetInsertBlock();
  Instruction *ResumeAt = &*Builder.GetInsertPoint();
  Function *F = Entry->getParent();
  BasicBlock *Done = Entry->splitBasicBlock(ResumeAt, Name + ".done");
  BasicBlock *Scan = BasicBlock::Create(C, Name + ".scan", F, Done);
  Entry->getTerminator()->eraseFromParent();
  BasicBlock *Probe = Entry;
  if (InteriorHit) {
    Probe = BasicBlock::Create(C, Name + ".check", F, Scan);
    Builder.SetInsertPoint(Entry);
    Builder.CreateCondBr(InteriorHit, Done, Probe,
                         MDBuilder(C).createBranchWeights(2000, 1));
  }
  Builder.SetInsertPoint(Probe);
  Value *End = nullptr;
  if (!Range.Start) {
    Range.Start = loadFirstHeapBound(Builder, M, "g_cjHeapRangeStart",
                                     Name + ".first.start");
    End = loadFirstHeapBound(Builder, M, "g_cjHeapRangeEnd", Name + ".first.end");
  }
  Value *FirstHit;
  if (CompareBounds && End) {
    // Direct comparisons can use x86 memory operands when the bounds
    // are only needed here.
    FirstHit = Builder.CreateAnd(Builder.CreateICmpUGE(PlaceI, Range.Start),
                                 Builder.CreateICmpULT(PlaceI, End),
                                 Name + ".first.hit");
  } else {
    Value *Offset = Builder.CreateSub(PlaceI, Range.Start);
    if (!Range.Size)
      Range.Size = Builder.CreateSub(End, Range.Start);
    FirstHit = Builder.CreateICmpULT(Offset, Range.Size, Name + ".first.hit");
  }
  Builder.CreateCondBr(FirstHit, Done, Scan,
                       MDBuilder(C).createBranchWeights(2000, 1));

  // A miss on entry 0 calls the one module-local cold scan.
  Builder.SetInsertPoint(Scan);
  CallInst *Slow = Builder.CreateCall(getHeapRangeScanSlow(M, *F), {PlaceI},
                                      Name + ".scan.hit");
  Function *ScanFn = Slow->getCalledFunction();
  Slow->setCallingConv(ScanFn->getCallingConv());
  if (ScanFn->hasFnAttribute("no_caller_saved_registers"))
    Slow->addFnAttr(Attribute::get(C, "no_caller_saved_registers"));
  Slow->addFnAttr(Attribute::get(C, "gc-leaf-function"));
  Slow->addFnAttr(Attribute::Cold);
  Slow->setDoesNotThrow();
  Builder.CreateBr(Done);

  Builder.SetInsertPoint(Done, Done->begin());
  PHINode *In = Builder.CreatePHI(Builder.getInt1Ty(), InteriorHit ? 3 : 2,
                                 Name + ".result");
  if (InteriorHit)
    In->addIncoming(Builder.getTrue(), Entry);
  In->addIncoming(Builder.getTrue(), Probe);
  In->addIncoming(Slow, Scan);
  Builder.SetInsertPoint(ResumeAt);
  return In;
}

// The slot-domain result is a phi of constants and the cold scan's i1 result
// whose only use is the domain branch of its own block. Branch from each decision point straight to the
// heap or accessor block, so no boolean is materialized and retested.
static void threadReservedHeapSlot(Value *InHeap) {
  auto *In = dyn_cast<PHINode>(InHeap);
  if (!In || !In->hasOneUse())
    return;
  BasicBlock *Done = In->getParent();
  auto *Br = dyn_cast<BranchInst>(Done->getTerminator());
  if (!Br || !Br->isConditional() || Br->getCondition() != In ||
      &Done->front() != In || In->getNextNode() != Br)
    return;
  BasicBlock *HeapBB = Br->getSuccessor(0);
  BasicBlock *PlainBB = Br->getSuccessor(1);
  // Store lowering threads the edges before populating these blocks. An empty
  // destination has no PHIs, and front() must not dereference its end sentinel.
  if (HeapBB == Done || PlainBB == Done ||
      (!HeapBB->empty() && isa<PHINode>(HeapBB->front())) ||
      (!PlainBB->empty() && isa<PHINode>(PlainBB->front())))
    return;
  for (unsigned I = In->getNumIncomingValues(); I-- > 0;) {
    Value *V = In->getIncomingValue(I);
    auto *Known = dyn_cast<ConstantInt>(V);
    BasicBlock *Pred = In->getIncomingBlock(I);
    // The cold scan's i1 result reaches Done over an unconditional edge;
    // branch on it in place instead of merging it into the phi.
    auto *PredBr = dyn_cast<BranchInst>(Pred->getTerminator());
    if (!Known && PredBr && PredBr->isUnconditional() &&
        V->getType()->isIntegerTy(1)) {
      BranchInst::Create(HeapBB, PlainBB, V, PredBr);
      PredBr->eraseFromParent();
      In->removeIncomingValue(I, /*DeletePHIIfEmpty=*/false);
      continue;
    }
    if (!Known || Pred->getTerminator()->getNumSuccessors() == 0)
      continue;
    unsigned Edges = 0;
    for (BasicBlock *Succ : successors(Pred))
      Edges += Succ == Done;
    if (Edges != 1)
      continue;
    Pred->getTerminator()->replaceSuccessorWith(Done, Known->isOne() ? HeapBB : PlainBB);
    In->removeIncomingValue(I, /*DeletePHIIfEmpty=*/false);
  }
  if (pred_empty(Done)) {
    Br->eraseFromParent();
    In->eraseFromParent();
    Done->eraseFromParent();
  }
}
template <typename KeyT, typename ValT>
using StdMap = std::unordered_map<KeyT, ValT>;
const static StdMap<unsigned, StringRef> IntrinsicMap{
    {Intrinsic::cj_gcwrite_ref, "CJ_MCC_WriteRefField"},
    {Intrinsic::cj_gcwrite_struct, "CJ_MCC_WriteStructField"},
    {Intrinsic::cj_gcwrite_static_ref, "CJ_MCC_WriteStaticRef"},
    {Intrinsic::cj_gcwrite_static_struct, "CJ_MCC_WriteStaticStruct"},
    {Intrinsic::cj_gcread_ref, "CJ_MCC_ReadRefField"},
    {Intrinsic::cj_gcread_weakref, "CJ_MCC_ReadWeakRef"},
    {Intrinsic::cj_gcread_struct, "CJ_MCC_ReadStructField"},
    {Intrinsic::cj_gcread_static_ref, "CJ_MCC_ReadStaticRef"},
    {Intrinsic::cj_gcread_static_struct, "CJ_MCC_ReadStaticStruct"},
    {Intrinsic::cj_copy_struct_field, "CJ_MCC_CopyStructField"},
    {Intrinsic::cj_array_copy_ref, "CJ_MCC_ArrayCopyRef"},
    {Intrinsic::cj_array_copy_struct, "CJ_MCC_ArrayCopyStruct"},
    {Intrinsic::cj_atomic_store, "CJ_MCC_AtomicWriteReference"},
    {Intrinsic::cj_atomic_load, "CJ_MCC_AtomicReadReference"},
    {Intrinsic::cj_atomic_swap, "CJ_MCC_AtomicSwapReference"},
    {Intrinsic::cj_atomic_compare_swap, "CJ_MCC_AtomicCompareAndSwapReference"},
    {Intrinsic::cj_assign_generic, "CJ_MCC_AssignGeneric"},
    {Intrinsic::cj_assign_local_generic, "CJ_MCC_AssignLocalGeneric"},
    {Intrinsic::cj_gcwrite_generic, "CJ_MCC_WriteGeneric"},
    {Intrinsic::cj_gcread_generic, "CJ_MCC_ReadGeneric"},
    {Intrinsic::cj_array_copy_generic, "CJ_MCC_ArrayCopyGeneric"},
    {Intrinsic::cj_gcwrite_generic_payload, "CJ_MCC_WriteGenericPayload"},
    {Intrinsic::cj_gcread_generic_payload, "CJ_MCC_ReadGenericPayload"}};

/// Declarations for Cangjie barrier functions.
class BarrierMaker {
public:
  BarrierMaker(Module &M, CJStructTypeGCInfo &GCInfo)
      : M(M), C(M.getContext()), GCInfo(GCInfo) {
    GCPtr = PointerType::get(Type::getInt8Ty(C), 1);
    I8Ptr = PointerType::get(Type::getInt8Ty(C), 0);
    SizeTy = M.getDataLayout().getIntPtrType(C);
  }

  ~BarrierMaker() = default;

  void replaceInstWithBarrier(IntrinsicInst *II) {
    if (II->isTailCall()) {
      II->setTailCall(false);
    }

    Function *Callee = getOrInsertRuntimeFunc(II);
    switch (II->getIntrinsicID()) {
    case Intrinsic::cj_gcwrite_generic_payload:
    case Intrinsic::cj_gcread_generic_payload: {
      IRBuilder<> Builder(II);
      // Payload layout sizes are i32; the runtime consumes size_t.
      Value *Size = Builder.CreateZExtOrTrunc(
          II->getArgOperand(2), SizeTy, "payload.size");
      replaceCallInst(Callee,
                      {II->getArgOperand(0), II->getArgOperand(1), Size}, II);
      break;
    }
    case Intrinsic::cj_gcwrite_ref:
      replaceCallInst(Callee, {II->getArgOperand(0), II->getArgOperand(1),
                               II->getArgOperand(2)}, II);
      break;
    case Intrinsic::cj_gcwrite_struct: {
      Value *GCTib = GCInfo.getOrInsertStructBarrierGCTib(*II, "CJBarrierLowering");
      Value *Param[6] = {II->getArgOperand(GCWriteStruct::BaseObj),
                         II->getArgOperand(GCWriteStruct::Dst),
                         II->getArgOperand(GCWriteStruct::Size),
                         II->getArgOperand(GCWriteStruct::Src),
                         II->getArgOperand(GCWriteStruct::Size), GCTib};
      // gcwrite.agg src has two case:
      // i8* on the stack and i8 addrspace(1)* on the heap.
      // The runtime function has only one signature. Here, the src of i8*
      // is converted to i8 addrspace(1)*.
      if (!isGCPointerType(II->getArgOperand(GCWriteStruct::Src)->getType())) {
        Param[3] = new AddrSpaceCastInst(II->getArgOperand(GCWriteStruct::Src),
                                         PointerType::get(Type::getInt8Ty(C), 1), "", II);
      }
      // Replace the original intrinsic with the runtime function.
      replaceCallInst(Callee, Param, II);
      break;
    }
    case Intrinsic::cj_gcread_struct: {
      Value *GCTib = GCInfo.getOrInsertStructBarrierGCTib(*II, "CJBarrierLowering");
      Value *Param[5] = {II->getArgOperand(GCReadStruct::Dst),
                         II->getArgOperand(GCReadStruct::BaseObj),
                         II->getArgOperand(GCReadStruct::Src),
                         II->getArgOperand(GCReadStruct::Size), GCTib};
      // Replace the original intrinsic with the runtime function.
      replaceCallInst(Callee, Param, II);
      break;
    }
    case Intrinsic::cj_gcread_static_struct:
    case Intrinsic::cj_gcwrite_static_struct: {
      Value *GCTib = GCInfo.getOrInsertStructBarrierGCTib(*II, "CJBarrierLowering");
      Value *Param[5] = {II->getArgOperand(GCWriteStaticStruct::Dst),
                         II->getArgOperand(GCWriteStaticStruct::Size),
                         II->getArgOperand(GCWriteStaticStruct::Src),
                         II->getArgOperand(GCWriteStaticStruct::Size), GCTib};
      // Replace the original intrinsic with the runtime function.
      replaceCallInst(Callee, Param, II);
      break;
    }
    case Intrinsic::cj_array_copy_ref:
    case Intrinsic::cj_array_copy_struct:
    case Intrinsic::cj_array_copy_generic: {
      Value *Param[6] = {II->getArgOperand(ArrayCopy::DstObj),
                         II->getArgOperand(ArrayCopy::DstPtr),
                         II->getArgOperand(ArrayCopy::Size),
                         II->getArgOperand(ArrayCopy::SrcObj),
                         II->getArgOperand(ArrayCopy::SrcPtr),
                         II->getArgOperand(ArrayCopy::Size)};
      // Replace the original intrinsic with the runtime function.
      replaceCallInst(Callee, Param, II);
      break;
    }
    default:
      II->setCalledFunction(Callee);
      break;
    }
  }

  void replaceCallInst(Function *Callee, ArrayRef<Value *> Args,
                       IntrinsicInst *II) const {
    IRBuilder<> Builder(II);
    // 32-bit targets declare the runtime size parameters as i32 while the
    // intrinsics always carry i64 sizes; fit integer arguments to the callee.
    SmallVector<Value *, 6> Fitted(Args.begin(), Args.end());
    FunctionType *FTy = Callee->getFunctionType();
    for (unsigned I = 0, E = Fitted.size(); I < E && I < FTy->getNumParams();
         ++I) {
      Type *PTy = FTy->getParamType(I);
      if (PTy->isIntegerTy() && Fitted[I]->getType()->isIntegerTy() &&
          PTy != Fitted[I]->getType())
        Fitted[I] = Builder.CreateZExtOrTrunc(Fitted[I], PTy);
    }
    CallInst *NewCI = Builder.CreateCall(Callee, Fitted);
    II->replaceAllUsesWith(NewCI);
    II->eraseFromParent();
  }

private:
  Module &M;
  LLVMContext &C;
  CJStructTypeGCInfo &GCInfo;
  DenseMap<StringRef, Function *> RTFuncMap;
  Type *GCPtr;
  Type *I8Ptr;
  Type *SizeTy;

  StringRef getRuntimeFuncName(IntrinsicInst *II) {
    Intrinsic::ID IID = II->getIntrinsicID();
    if (IID == Intrinsic::cj_gcwrite_ref) {
      if (storeStrength(II) == GCWriteRef::Strong) return "CJ_MCC_WriteRefField_Strong";
      if (storeStrength(II) == GCWriteRef::NoKeepAlive) return "CJ_MCC_WriteRefField_Weak";
    }
    auto Itr = IntrinsicMap.find(IID);
    assert(Itr != IntrinsicMap.end() && "Runtime Intrinsic don`t exist.");
    return Itr->second;
  }

  Function *getOrInsertRuntimeFunc(IntrinsicInst *II) {
    StringRef Callee = getRuntimeFuncName(II);
    assert(Callee != "" && "Callee don`t exist.");
    auto Itr = RTFuncMap.find(Callee);
    if (Itr != RTFuncMap.end())
      return Itr->second;
    // add dstLen to runtime API
    FunctionType *FuncType = nullptr;
    switch (II->getIntrinsicID()) {
    case Intrinsic::cj_gcwrite_generic_payload:
    case Intrinsic::cj_gcread_generic_payload:
      FuncType = FunctionType::get(Type::getVoidTy(C),
          {II->getArgOperand(0)->getType(), II->getArgOperand(1)->getType(),
           SizeTy}, false);
      break;
    case Intrinsic::cj_gcwrite_ref:
      FuncType = FunctionType::get(Type::getVoidTy(C),
          {II->getArgOperand(0)->getType(), II->getArgOperand(1)->getType(),
           II->getArgOperand(2)->getType()}, false);
      break;
    case Intrinsic::cj_gcwrite_struct: {
      Type *ParamType[6] = {GCPtr, GCPtr, SizeTy, GCPtr, SizeTy, I8Ptr};
      FuncType = FunctionType::get(Type::getVoidTy(C), ParamType, false);
      break;
    }
    case Intrinsic::cj_gcread_struct: {
      Type *ParamType[5] = {I8Ptr, GCPtr, GCPtr, SizeTy, I8Ptr};
      FuncType = FunctionType::get(Type::getVoidTy(C), ParamType, false);
      break;
    }
    case Intrinsic::cj_gcread_static_struct:
    case Intrinsic::cj_gcwrite_static_struct: {
      Type *ParamType[5] = {I8Ptr, SizeTy, I8Ptr, SizeTy, I8Ptr};
      FuncType = FunctionType::get(Type::getVoidTy(C), ParamType, false);
      break;
    }
    case Intrinsic::cj_array_copy_ref:
    case Intrinsic::cj_array_copy_struct:
    case Intrinsic::cj_array_copy_generic: {
      Type *ParamType[6] = {GCPtr, GCPtr, SizeTy, GCPtr, GCPtr, SizeTy};
      FuncType = FunctionType::get(Type::getVoidTy(C), ParamType, false);
      break;
    }
    default:
      FuncType = II->getFunctionType();
      break;
    }
    Function *Func =
        cast<Function>(M.getOrInsertFunction(Callee, FuncType).getCallee());
    RTFuncMap.insert({Callee, Func});
    return Func;
  }
};

// ZBarrierSet::barrier_needed (zBarrierSet.cpp:230-244): the storage
// contract, not the collection phase, determines whether a barrier is needed.
// Preserve the slot-domain proof for plain stack/value storage. Delegates to
// the shared isCJPlainStorage provenance check (excluding GlobalValue / null /
// undef / AS1).
static bool isPlainStorage(Value *Dst) {
  return isCJPlainStorage(Dst);
}

static bool isPlainStorage(CallBase *CI) {
  Value *Dst = nullptr;
  switch (CI->getIntrinsicID()) {
  case Intrinsic::cj_gcwrite_ref:
    Dst = getPointerArg(CI);
    break;
  case Intrinsic::cj_gcwrite_struct:
    Dst = getDest(CI);
    break;
  default:
    return false;
  }

  return isPlainStorage(Dst);
}

static bool isAllocation(CallInst *CI);
static uint64_t getBoundedArrayAllocationBytes(const GCStatepointInst *SP);

// Return the guaranteed allocation extent at offset zero. A loop-carried
// object can return to the same phi through one or more relocations. Walk
// the entire graph once: every reachable definition must be a forwarding
// edge or a sized allocation. Taking the minimum over the leaves avoids
// caching a partial result while visiting a cycle.
static uint64_t getAllocatedObjectBytes(Value *Ptr) {
  SmallVector<Value *, 16> Worklist{Ptr};
  SmallPtrSet<Value *, 16> Seen;
  uint64_t Min = UINT64_MAX;
  while (!Worklist.empty()) {
    Value *V = Worklist.pop_back_val();
    if (!Seen.insert(V).second)
      continue;
    if (Seen.size() > 64 || !V->getType()->isPointerTy() ||
        V->getType()->getPointerAddressSpace() != 1)
      return 0;

    if (auto *Phi = dyn_cast<PHINode>(V)) {
      append_range(Worklist, Phi->incoming_values());
      continue;
    }
    if (auto *Select = dyn_cast<SelectInst>(V)) {
      Worklist.push_back(Select->getTrueValue());
      Worklist.push_back(Select->getFalseValue());
      continue;
    }
    if (auto *Reloc = dyn_cast<GCRelocateInst>(V)) {
      if (Reloc->getBasePtr() != Reloc->getDerivedPtr())
        return 0;
      Worklist.push_back(Reloc->getDerivedPtr());
      continue;
    }
    if (auto *Cast = dyn_cast<BitCastOperator>(V)) {
      Worklist.push_back(Cast->getOperand(0));
      continue;
    }
    auto *Result = dyn_cast<GCResultInst>(V);
    if (!Result)
      return 0;
    auto *SP = dyn_cast<GCStatepointInst>(Result->getStatepoint());
    const Function *Callee = SP ? SP->getActualCalledFunction() : nullptr;
    if (!Callee || SP->actual_arg_size() < 2)
      return 0;
    StringRef Name = Callee->getName();
    if (isCangjieNewObjFunction(Name) || Name == "CJ_MCC_NewPinnedObject") {
      auto *Size = dyn_cast<ConstantInt>((SP->actual_arg_begin() + 1)->get());
      if (!Size || Size->isNegative() || !Size->getValue().isIntN(64))
        return 0;
      Min = std::min(Min, Size->getZExtValue());
    } else {
      Min = std::min(Min, getBoundedArrayAllocationBytes(SP));
    }
    if (!Min)
      return 0;
  }
  return Min == UINT64_MAX ? 0 : Min;
}

// A GEP without inbounds makes no in-object promise. A constant field offset
// below the allocated size of a proven object start still addresses that
// object, so the reserved-range test would hit (the runtime publishes every
// ZGC reservation). Offsets are accumulated modulo the index width, as the
// address is.
static bool isAllocatedObjectField(GEPOperator *GEP) {
  auto *I = dyn_cast<Instruction>(GEP);
  if (!I)
    return false;
  const DataLayout &DL = I->getModule()->getDataLayout();
  APInt Offset(DL.getIndexTypeSizeInBits(GEP->getType()), 0);
  Value *Base = GEP;
  for (;;) {
    if (auto *Inner = dyn_cast<GEPOperator>(Base)) {
      if (!Inner->accumulateConstantOffset(DL, Offset))
        return false;
      Base = Inner->getPointerOperand();
    } else if (auto *Cast = dyn_cast<BitCastOperator>(Base)) {
      Base = Cast->getOperand(0);
    } else {
      break;
    }
  }
  return !Offset.isNegative() && Offset.ult(getAllocatedObjectBytes(Base));
}

static bool hasProvenNonHeapDestination(Value *Slot);

static bool hasHeapSlotMetadata(Instruction *I, Value *Slot) {
  MDNode *MD = I->getMetadata("cj.heap.slot");
  return MD && !MD->getNumOperands() &&
         Slot->getType()->getPointerAddressSpace() == 1 &&
         !hasProvenNonHeapDestination(Slot);
}

static bool isAlwaysHeapAllocatorName(StringRef Name) {
  return isCangjieNewObjFunction(Name) || Name == "CJ_MCC_NewPinnedObject" ||
         Name == "CJ_MCC_NewWeakRefObject" ||
         Name == "CJ_MCC_NewAndInitEnumTupleObject" ||
         Name == "CJ_MCC_NewArray" || Name == "CJ_MCC_NewArray8" ||
         Name == "CJ_MCC_NewArray16" || Name == "CJ_MCC_NewArray32" ||
         Name == "CJ_MCC_NewArray64" || Name == "CJ_MCC_NewObjArray" ||
         Name == "CJ_MCC_NewArrayGeneric";
}

// Strip only null-preserving casts and same-object GC relocations.
// Never strip GEPs, AddrSpaceCasts, Freeze, PHIs, or Selects here.
static Value *stripRelocsAndBitCasts(Value *V) {
  for (unsigned Depth = 0; Depth != 32 && V; ++Depth) {
    if (auto *Cast = dyn_cast<BitCastOperator>(V)) {
      V = Cast->getOperand(0);
    } else if (auto *Reloc = dyn_cast<GCRelocateInst>(V)) {
      if (Reloc->getIntrinsicID() != Intrinsic::cj_gc_relocate ||
          Reloc->getBasePtr() != Reloc->getDerivedPtr())
        break;
      V = Reloc->getDerivedPtr();
    } else {
      break;
    }
  }
  return V;
}

static bool condImpliesNonNull(Value *Cond, bool NeedTrue, Value *CanonVal,
                               unsigned Depth = 0) {
  if (!Cond || Depth > 4)
    return false;
  if (auto *IC = dyn_cast<ICmpInst>(Cond)) {
    auto Pred = IC->getPredicate();
    if ((NeedTrue && Pred != ICmpInst::ICMP_NE) ||
        (!NeedTrue && Pred != ICmpInst::ICMP_EQ))
      return false;
    Value *Op0 = IC->getOperand(0);
    Value *Op1 = IC->getOperand(1);
    if (isa<ConstantPointerNull>(Op1) &&
        stripRelocsAndBitCasts(Op0) == CanonVal)
      return true;
    if (isa<ConstantPointerNull>(Op0) &&
        stripRelocsAndBitCasts(Op1) == CanonVal)
      return true;
    return false;
  }
  if (auto *BO = dyn_cast<BinaryOperator>(Cond)) {
    if (NeedTrue && BO->getOpcode() == Instruction::And)
      return condImpliesNonNull(BO->getOperand(0), true, CanonVal, Depth + 1) ||
             condImpliesNonNull(BO->getOperand(1), true, CanonVal, Depth + 1);
    if (!NeedTrue && BO->getOpcode() == Instruction::Or)
      return condImpliesNonNull(BO->getOperand(0), false, CanonVal,
                                Depth + 1) ||
             condImpliesNonNull(BO->getOperand(1), false, CanonVal, Depth + 1);
  }
  return false;
}

static bool edgeProvesNonNull(BasicBlock *Pred, BasicBlock *Succ,
                              Value *CanonVal) {
  if (!Pred || !Succ)
    return false;
  auto *BI = dyn_cast<BranchInst>(Pred->getTerminator());
  if (!BI || !BI->isConditional() || BI->getSuccessor(0) == BI->getSuccessor(1))
    return false;
  if (BI->getSuccessor(0) == Succ)
    return condImpliesNonNull(BI->getCondition(), /*NeedTrue=*/true, CanonVal);
  if (BI->getSuccessor(1) == Succ)
    return condImpliesNonNull(BI->getCondition(), /*NeedTrue=*/false, CanonVal);
  return false;
}

// Prove V != null at block AtBB (or specifically on the incoming edge
// FromPred -> AtBB when checking a PHI incoming value). Because Cangjie emits
// !untrusted_ref exclusively on Enum/Option<Ref> loads (IRBuilder.cj:594-596,
// IRBuilderAggregate.cj:182-185, IRBuilderArray.cj:326-328,
// CJBarrierSplit.cpp:375-378), a non-null !untrusted_ref value loaded from a
// heap or global static slot cannot be None (null) and cannot be a @local/stack
// object.
static bool isProvenNonNullAt(Value *V, BasicBlock *AtBB, BasicBlock *FromPred,
                              const DominatorTree &DT) {
  if (!V || !AtBB)
    return false;
  Value *Canon = stripRelocsAndBitCasts(V);
  if (auto *I = dyn_cast<Instruction>(V))
    if (I->getMetadata(LLVMContext::MD_nonnull))
      return true;
  if (auto *I = dyn_cast<Instruction>(Canon))
    if (I->getMetadata(LLVMContext::MD_nonnull))
      return true;
  if (FromPred && edgeProvesNonNull(FromPred, AtBB, Canon))
    return true;
  BasicBlock *StartBB = FromPred ? FromPred : AtBB;
  DomTreeNode *Node = DT.getNode(StartBB);
  for (unsigned Depth = 0; Depth != 16 && Node && Node->getIDom();
       ++Depth, Node = Node->getIDom()) {
    BasicBlock *CurBB = Node->getBlock();
    BasicBlock *SinglePred = CurBB->getSinglePredecessor();
    if (SinglePred && edgeProvesNonNull(SinglePred, CurBB, Canon))
      return true;
  }
  return false;
}

// ZBarrierSetC2::set_barrier_data (zBarrierSetC2.cpp:341-364) determines
// the storage domain before emitting the barrier. Cangjie also has stack
// objects and headerless value storage in AS1: AS1 alone is not a proof.
// Inspect the final allocation statepoint, after partial escape analysis.
// Use a cycle-safe greatest-fixed-point subgraph proof (requiring at least one
// concrete heap leaf so vacuous cycles fail closed).
// FieldOffsets admits isAllocatedObjectField for the domain test only; the
// dominance elision admits non-inbounds slots only through
// isAllocationSlotStore, which also requires the allocation dominator.
static bool hasHeapAllocationOrigin(Value *Root, bool FieldOffsets,
                                    BasicBlock *AtBB = nullptr,
                                    const DominatorTree *DT = nullptr) {
  struct OriginItem {
    Value *Ptr;
    BasicBlock *CtxBB;
    BasicBlock *CtxPred;
    bool ProvenNonNull;
  };
  SmallVector<OriginItem, 16> Worklist{{Root, AtBB, nullptr, false}};
  // Map each visited Value* to whether it was only checked under a stronger
  // ProvenNonNull assumption (true) or already passed without it (false).
  DenseMap<Value *, bool> SeenNonNull;
  bool SawHeapLeaf = false;
  while (!Worklist.empty()) {
    OriginItem Item = Worklist.pop_back_val();
    Value *Ptr = Item.Ptr;
    if (!Ptr->getType()->isPointerTy() ||
        Ptr->getType()->getPointerAddressSpace() != 1)
      return false;

    bool NonNullHere = Item.ProvenNonNull;
    if (!NonNullHere && CJUntrustedNonNullHeap && DT && Item.CtxBB &&
        isProvenNonNullAt(Ptr, Item.CtxBB, Item.CtxPred, *DT))
      NonNullHere = true;

    auto SeenIt = SeenNonNull.find(Ptr);
    if (SeenIt != SeenNonNull.end()) {
      // Skip only if we already verified Ptr under an equal or weaker
      // (more demanding) non-null assumption.
      if (!SeenIt->second || NonNullHere)
        continue;
      SeenIt->second = false;
    } else {
      if (SeenNonNull.size() >= 64)
        return false;
      SeenNonNull[Ptr] = NonNullHere;
    }

    // A proven-non-null merge (e.g. Option<Class> phi [heap, some], [null, none]
    // guarded by icmp ne %p, null) excludes the null arm at runtime; still
    // require at least one concrete heap leaf (SawHeapLeaf).
    if (isa<ConstantPointerNull>(Ptr)) {
      if (CJUntrustedNonNullHeap && NonNullHere)
        continue;
      return false;
    }

    // PEA may store one stack object in another. A heap or global
    // source slot excludes stack-promoted referents. An !untrusted_ref enum or
    // Option<Ref> read is admitted only when proven non-null at this use/edge.
    if (auto *Read = dyn_cast<IntrinsicInst>(Ptr)) {
      if (Read->getMetadata(LLVMContext::MD_untrusted_ref)) {
        if (!CJUntrustedNonNullHeap || !NonNullHere)
          return false;
      }
      switch (Read->getIntrinsicID()) {
      case Intrinsic::cj_gcread_static_ref:
        if (!isa<GlobalVariable>(
                Read->getArgOperand(0)->stripInBoundsOffsets()))
          return false;
        SawHeapLeaf = true;
        continue;
      case Intrinsic::cj_gcread_ref:
      case Intrinsic::cj_gcread_weakref: {
        Value *Slot = Read->getArgOperand(GCReadRef::FieldPtr);
        if (hasHeapSlotMetadata(Read, Slot)) {
          SawHeapLeaf = true;
          continue;
        }
        Worklist.push_back({Slot, Read->getParent(), nullptr, false});
        continue;
      }
      default:
        break;
      }
    }
    // On a slot-address instruction the annotation describes this address.
    if (isa<GetElementPtrInst, BitCastInst>(Ptr) &&
        hasHeapSlotMetadata(cast<Instruction>(Ptr), Ptr)) {
      SawHeapLeaf = true;
      continue;
    }
    if (auto *Result = dyn_cast<GCResultInst>(Ptr)) {
      auto *SP = dyn_cast<GCStatepointInst>(Result->getStatepoint());
      const Function *Callee = SP ? SP->getActualCalledFunction() : nullptr;
      if (!Callee || !isAlwaysHeapAllocatorName(Callee->getName()))
        return false;
      SawHeapLeaf = true;
      continue;
    }
    if (auto *Relocate = dyn_cast<GCRelocateInst>(Ptr)) {
      bool KeepNN =
          NonNullHere && Relocate->getBasePtr() == Relocate->getDerivedPtr();
      Worklist.push_back(
          {Relocate->getDerivedPtr(), Item.CtxBB, Item.CtxPred, KeepNN});
      continue;
    }
    if (auto *GEP = dyn_cast<GEPOperator>(Ptr)) {
      if (GEP->isInBounds()) {
        Worklist.push_back(
            {GEP->getPointerOperand(), Item.CtxBB, Item.CtxPred, false});
        continue;
      }
      if (FieldOffsets && isAllocatedObjectField(GEP)) {
        SawHeapLeaf = true;
        continue;
      }
      return false;
    }
    if (auto *Op = dyn_cast<Operator>(Ptr)) {
      if (Op->getOpcode() == Instruction::BitCast ||
          Op->getOpcode() == Instruction::AddrSpaceCast ||
          Op->getOpcode() == Instruction::Freeze) {
        bool KeepNN = NonNullHere && Op->getOpcode() == Instruction::BitCast;
        Worklist.push_back(
            {Op->getOperand(0), Item.CtxBB, Item.CtxPred, KeepNN});
        continue;
      }
    }
    if (auto *Phi = dyn_cast<PHINode>(Ptr)) {
      if (Phi->getNumIncomingValues() == 0)
        return false;
      for (unsigned I = 0, E = Phi->getNumIncomingValues(); I != E; ++I)
        Worklist.push_back({Phi->getIncomingValue(I), Phi->getParent(),
                            Phi->getIncomingBlock(I), NonNullHere});
      continue;
    }
    if (auto *Select = dyn_cast<SelectInst>(Ptr)) {
      bool TrueNN = NonNullHere;
      bool FalseNN = NonNullHere;
      if (CJUntrustedNonNullHeap && !TrueNN &&
          condImpliesNonNull(Select->getCondition(), /*NeedTrue=*/true,
                             stripRelocsAndBitCasts(Select->getTrueValue())))
        TrueNN = true;
      if (CJUntrustedNonNullHeap && !FalseNN &&
          condImpliesNonNull(Select->getCondition(), /*NeedTrue=*/false,
                             stripRelocsAndBitCasts(Select->getFalseValue())))
        FalseNN = true;
      Worklist.push_back(
          {Select->getTrueValue(), Item.CtxBB, Item.CtxPred, TrueNN});
      Worklist.push_back(
          {Select->getFalseValue(), Item.CtxBB, Item.CtxPred, FalseNN});
      continue;
    }
    return false;
  }
  return SawHeapLeaf;
}

static bool hasProvenHeapDestination(Value *Dst, bool FieldOffsets = false,
                                     BasicBlock *AtBB = nullptr,
                                     const DominatorTree *DT = nullptr) {
  bool Proven = hasHeapAllocationOrigin(Dst, FieldOffsets, AtBB, DT);
  if (Proven && isPlainStorage(Dst))
    report_fatal_error("conflicting heap and non-heap destination proofs");
  return Proven;
}

// A single native or fabricated input invalidates the frontend heap proof.
// This is an existential test, unlike isPlainStorage: a mixed slot still
// needs the runtime domain check, even when the owner is null.
static bool hasProvenNonHeapDestination(Value *Slot) {
  SmallVector<Value *, 8> Worklist{Slot};
  SmallPtrSet<Value *, 16> Seen;
  while (!Worklist.empty()) {
    Value *V = Worklist.pop_back_val();
    if (!Seen.insert(V).second)
      continue;
    if (!V->getType()->isPointerTy() ||
        V->getType()->getPointerAddressSpace() != 1 || isa<AllocaInst>(V) ||
        isa<GlobalValue>(V) || isa<ConstantPointerNull>(V) || isa<UndefValue>(V))
      return true;
    if (auto *Phi = dyn_cast<PHINode>(V)) {
      append_range(Worklist, Phi->incoming_values());
    } else if (auto *Sel = dyn_cast<SelectInst>(V)) {
      Worklist.push_back(Sel->getTrueValue());
      Worklist.push_back(Sel->getFalseValue());
    } else if (auto *GEP = dyn_cast<GEPOperator>(V)) {
      Worklist.push_back(GEP->getPointerOperand());
    } else if (auto *Reloc = dyn_cast<GCRelocateInst>(V)) {
      Worklist.push_back(Reloc->getDerivedPtr());
    } else if (auto *II = dyn_cast<IntrinsicInst>(V)) {
      if (II->getIntrinsicID() == Intrinsic::ptrmask)
        Worklist.push_back(II->getArgOperand(0));
    } else if (auto *Op = dyn_cast<Operator>(V)) {
      switch (Op->getOpcode()) {
      case Instruction::Select: // Constant expression.
        Worklist.push_back(Op->getOperand(1));
        Worklist.push_back(Op->getOperand(2));
        break;
      case Instruction::IntToPtr:
        return true;
      case Instruction::BitCast:
      case Instruction::AddrSpaceCast:
      case Instruction::Freeze:
        Worklist.push_back(Op->getOperand(0));
        break;
      }
    }
  }
  return false;
}

// This metadata describes the slot, not its owner or the loaded value.
static bool isHeapFieldSlot(CallInst *CI, Value *Slot,
                            const DominatorTree *DT = nullptr) {
  if (CI->getIntrinsicID() == Intrinsic::cj_gcread_ref ||
      CI->getIntrinsicID() == Intrinsic::cj_gcread_weakref ||
      CI->getIntrinsicID() == Intrinsic::cj_gcwrite_ref)
    if (hasHeapSlotMetadata(CI, Slot))
      return true;
  return hasProvenHeapDestination(Slot, /*FieldOffsets=*/true, CI->getParent(),
                                  DT);
}

// ZGC barrierSetC2.cpp:973-999. Unknown (including dynamic) offsets must not
// become a new base with an apparently concrete zero displacement.
static Value *getAccessAddress(CallInst *Access) {
  switch (Access->getIntrinsicID()) {
  case Intrinsic::cj_atomic_load:
    return Access->getArgOperand(AtomicLoad::Field);
  case Intrinsic::cj_atomic_store:
    return Access->getArgOperand(AtomicStore::Field);
  case Intrinsic::cj_atomic_swap:
    return Access->getArgOperand(AtomicSwap::Field);
  case Intrinsic::cj_atomic_compare_swap:
    return Access->getArgOperand(AtomicCompareSwap::Field);
  default:
    return getPointerArg(Access);
  }
}

static Value *getBaseAndOffset(CallInst *Access, APInt &Offset,
                               bool &UnknownOffset) {
  UnknownOffset = false;
  Value *Base = getAccessAddress(Access);
  const DataLayout &DL = Access->getModule()->getDataLayout();
  Offset = APInt(DL.getIndexTypeSizeInBits(Base->getType()), 0);
  for (;;) {
    if (auto *GEP = dyn_cast<GEPOperator>(Base)) {
      if (!GEP->accumulateConstantOffset(DL, Offset))
        UnknownOffset = true;
      Base = GEP->getPointerOperand();
    } else if (auto *Cast = dyn_cast<BitCastOperator>(Base)) {
      Base = Cast->getOperand(0);
    } else {
      return !UnknownOffset && Offset.isNegative() ? nullptr : Base;
    }
  }
}

// Whether two slots with the same base and a variable offset have the same
// address. C2 gives up on an offset which is not concrete (ZGC
// barrierSetC2.cpp:1103-1108). The IR still names the index, so compare the
// offsets term by term. An address may be computed again for each use, so equal
// slots need not be the same value.
//
// This only holds if one access dominates the other. The base and all indices
// then dominate the first access as well. None of them can execute again
// between its last execution and the second access, so equal terms have equal
// values even if the accesses are in a loop.
static bool hasSameVariableOffset(Value *SlotA, Value *SlotB,
                                  const DataLayout &DL) {
  if (SlotA == SlotB)
    return true;
  const unsigned Bits = DL.getIndexTypeSizeInBits(SlotA->getType());
  if (Bits != DL.getIndexTypeSizeInBits(SlotB->getType()))
    return false;
  using VariableTerms = SmallMapVector<Value *, APInt, 4>;
  auto Decompose = [&](Value *Slot, VariableTerms &Terms, APInt &Offset) {
    for (;;) {
      if (auto *GEP = dyn_cast<GEPOperator>(Slot)) {
        if (!GEP->collectOffset(DL, Bits, Terms, Offset))
          return false;
        Slot = GEP->getPointerOperand();
      } else if (auto *Cast = dyn_cast<BitCastOperator>(Slot)) {
        Slot = Cast->getOperand(0);
      } else {
        return true;
      }
    }
  };
  VariableTerms TermsA, TermsB;
  APInt OffsetA(Bits, 0), OffsetB(Bits, 0);
  if (!Decompose(SlotA, TermsA, OffsetA) || !Decompose(SlotB, TermsB, OffsetB))
    return false;
  return OffsetA == OffsetB && TermsA.size() == TermsB.size() &&
         llvm::all_of(TermsA, [&](const auto &Term) {
           auto It = TermsB.find(Term.first);
           return It != TermsB.end() && It->second == Term.second;
         });
}

// ZGC barrierSetC2.cpp:1005-1038: classify the allocation separately from
// the address offset. Cangjie encodes the array kind in its allocation entry,
// rather than in a Java array CheckCastPP following the allocation phi.
static bool isArrayAllocation(CallInst *CI) {
  auto *Result = dyn_cast<GCResultInst>(CI);
  auto *SP = Result ? dyn_cast<GCStatepointInst>(Result->getStatepoint()) : nullptr;
  Function *Callee = SP ? SP->getActualCalledFunction() : nullptr;
  if (!Callee)
    return false;
  StringRef Name = Callee->getName();
  return Name == "CJ_MCC_NewArray" || Name == "CJ_MCC_NewObjArray" ||
         Name == "CJ_MCC_NewArray8" || Name == "CJ_MCC_NewArray16" ||
         Name == "CJ_MCC_NewArray32" || Name == "CJ_MCC_NewArray64";
}

// TypeInfo operands may name an internal alias of the defined TypeInfo.
// Value::stripPointerCastsAndAliases() would also follow interposable
// aliases, whose link-time aliasee need not be this initializer.
static const GlobalVariable *getDefinitiveTypeInfo(const Value *V) {
  for (unsigned Depth = 0; Depth != 8; ++Depth) {
    V = V->stripPointerCasts();
    auto *GA = dyn_cast<GlobalAlias>(V);
    if (!GA) {
      auto *GV = dyn_cast<GlobalVariable>(V);
      return GV && GV->hasDefinitiveInitializer() ? GV : nullptr;
    }
    if (GA->isInterposable())
      return nullptr;
    V = GA->getAliasee();
  }
  return nullptr;
}

// Exact MArray extent of a constant-length array allocation entry, or 0.
// Runtime MArray::NewArray/NewKnownWidthArray: CalculateArraySize is
// sizeof(MArray) + nElems * elemBytes, where a CJ_MCC_NewArray component of
// negative kind (every IsObjectType kind is negative) uses the reference
// size and any other component its componentSize (MArray.inline.h:121-160;
// MClass.h superTypeInfo/componentTypeInfo union).
static uint64_t getArrayAllocationBytes(const GCStatepointInst *SP) {
  Function *Callee = SP->getActualCalledFunction();
  if (!Callee || SP->actual_arg_size() < 2)
    return 0;
  StringRef Name = Callee->getName();
  const DataLayout &DL = SP->getModule()->getDataLayout();
  uint64_t ElementBytes = 0;
  if (Name == "CJ_MCC_NewArray8") ElementBytes = 1;
  else if (Name == "CJ_MCC_NewArray16") ElementBytes = 2;
  else if (Name == "CJ_MCC_NewArray32") ElementBytes = 4;
  else if (Name == "CJ_MCC_NewArray64") ElementBytes = 8;
  else if (Name == "CJ_MCC_NewObjArray") ElementBytes = DL.getPointerSize(1);
  else if (Name == "CJ_MCC_NewArray") {
    const GlobalVariable *ArrayTI =
        getDefinitiveTypeInfo(SP->actual_arg_begin()->get());
    auto *ArrayData = ArrayTI
        ? dyn_cast<ConstantStruct>(ArrayTI->getInitializer())
        : nullptr;
    if (!ArrayData || ArrayData->getNumOperands() <= CIT_SUPER)
      return 0;
    const GlobalVariable *ComponentTI =
        getDefinitiveTypeInfo(ArrayData->getOperand(CIT_SUPER));
    auto *ComponentData = ComponentTI
        ? dyn_cast<ConstantStruct>(ComponentTI->getInitializer())
        : nullptr;
    if (!ComponentData || ComponentData->getNumOperands() <= CIT_SIZE)
      return 0;
    auto *Kind = dyn_cast<ConstantInt>(ComponentData->getOperand(CIT_TYPE));
    auto *Size = dyn_cast<ConstantInt>(ComponentData->getOperand(CIT_SIZE));
    if (!Kind || !Size || Kind->getSExtValue() == TK_GENERIC ||
        Kind->getSExtValue() == TK_GENERIC_CUSTOM)
      return 0;
    ElementBytes = Kind->isNegative() ? DL.getPointerSize(1)
                                      : Size->getZExtValue();
  }
  if (!ElementBytes)
    return 0;
  auto *Length = dyn_cast<ConstantInt>((SP->actual_arg_begin() + 1)->get());
  // The length is an i64 at offset 8 on 32-bit targets as well, so the header
  // size does not depend on the pointer size.
  const uint64_t HeaderBytes = CangjieRuntimeLayout::ArrayHeaderSize;
  if (!Length || Length->isNegative() ||
      Length->getValue().ugt((UINT64_MAX - HeaderBytes) / ElementBytes))
    return 0;
  return HeaderBytes + Length->getZExtValue() * ElementBytes;
}

static uint64_t getBoundedArrayAllocationBytes(const GCStatepointInst *SP) {
  uint64_t Bytes = getArrayAllocationBytes(SP);
  return Bytes <= CangjieRuntimeLayout::ArrayInitSegmentSize ? Bytes : 0;
}

// ZGC barrierSetC2.cpp:1041-1064. At this pipeline point the allocation
// result has not yet been expanded to a fast/slow-path merge phi. Only runtime
// entries covered by on_slowpath_allocation_exit may promise raw-null storage.
static bool isAllocation(CallInst *CI) {
  auto *Result = dyn_cast<GCResultInst>(CI);
  auto *SP = Result ? dyn_cast<GCStatepointInst>(Result->getStatepoint()) : nullptr;
  Function *Callee = SP ? SP->getActualCalledFunction() : nullptr;
  if (!Callee)
    return false;
  StringRef Name = Callee->getName();
  if (isCangjieNewObjFunction(Name) || Name == "CJ_MCC_NewPinnedObject")
    return true;

  // AOT has no deoptimization at the slow-path exit (zBarrierSet.cpp:275-301).
  // Segmented initialization can yield after allocating, so exclude arrays
  // unless the entire allocation fits within its first 64 KiB segment, the
  // same bound under which the runtime array entries call
  // on_slowpath_allocation_exit (CompilerCalls.cpp:167-255).
  // CJRuntimeLowering also passes an optional third fast-path size hint.
  // It can be poison; derive the bound from the runtime's length and layout.
  return getBoundedArrayAllocationBytes(SP) != 0;
}

// ZGC barrierSetC2.cpp:905-918: all statepoints, not just polling stubs.
static bool blockHasSafepoint(BasicBlock::iterator From,
                              BasicBlock::iterator To) {
  return llvm::any_of(make_range(From, To), [](Instruction &I) {
    if (isa<GCStatepointInst>(&I))
      return true;
    // A native call which has yet to be wrapped still enters a safe region.
    auto *CB = dyn_cast<CallBase>(&I);
    return CB && hasNativeStubTransition(*CB);
  });
}

static bool blockHasSafepoint(BasicBlock *BB) {
  return blockHasSafepoint(BB->begin(), BB->end());
}

// Whether a path from the last execution of From to To crosses a safepoint.
// From must dominate To. ZGC barrierSetC2.cpp:1126-1156 scans whole blocks,
// which loses little in C2, where a Catch ends the block of a Java call
// (cfgnode.hpp:679-682). A statepoint does not end an IR block, so scan only
// the part of each end block which lies between the two instructions.
static bool hasSafepointBetween(Instruction *From, Instruction *To) {
  BasicBlock *FromBB = From->getParent();
  BasicBlock *ToBB = To->getParent();
  BasicBlock::iterator AfterFrom = std::next(From->getIterator());
  if (FromBB == ToBB)
    return blockHasSafepoint(AfterFrom, To->getIterator());
  if (blockHasSafepoint(ToBB->begin(), To->getIterator()))
    return true;
  // ToBB is not marked visited. If it is on a cycle which avoids From, then the
  // walk reaches it again and scans all of it, including the part after To.
  SmallVector<BasicBlock *, 16> Stack(predecessors(ToBB));
  SmallPtrSet<BasicBlock *, 16> Visited;
  while (!Stack.empty()) {
    BasicBlock *BB = Stack.pop_back_val();
    if (!Visited.insert(BB).second)
      continue;
    if (BB == FromBB) {
      if (blockHasSafepoint(AfterFrom, BB->end()))
        return true;
      continue;
    }
    if (blockHasSafepoint(BB))
      return true;
    llvm::append_range(Stack, predecessors(BB));
  }
  return false;
}

// Decode a C11 AtomicOrderingCABI operand (0=relaxed, 1=consume, 2=acquire,
// 3=release, 4=acq_rel, 5=seq_cst) for an atomic load. Invalid load orderings
// (release, acq_rel, or out-of-range values) return std::nullopt so lowering
// falls back to the runtime slow-path accessor (CJ_MCC_AtomicReadReference).
static std::optional<AtomicOrdering>
decodeC11LoadAtomicOrdering(const Value *OrderVal) {
  const auto *AO = dyn_cast_or_null<ConstantInt>(OrderVal);
  if (!AO)
    return std::nullopt;
  switch (AO->getZExtValue()) {
  case static_cast<uint64_t>(AtomicOrderingCABI::relaxed):
    return AtomicOrdering::Monotonic;
  case static_cast<uint64_t>(AtomicOrderingCABI::consume):
  case static_cast<uint64_t>(AtomicOrderingCABI::acquire):
    return AtomicOrdering::Acquire;
  case static_cast<uint64_t>(AtomicOrderingCABI::seq_cst):
    return AtomicOrdering::SequentiallyConsistent;
  default:
    return std::nullopt;
  }
}

// ZGC zBarrierSetC2.cpp:476-478. Atomic writes/RMWs currently use the runtime
// Access API (A6), with no inline elided consumer. Never attach a dead proof.
static void elideDominatedBarrier(CallInst *Access) {
  switch (Access->getIntrinsicID()) {
  case Intrinsic::cj_gcread_ref:
  case Intrinsic::cj_gcwrite_ref:
    break;
  case Intrinsic::cj_atomic_load:
    if (decodeC11LoadAtomicOrdering(getAtomicOrder(Access)).has_value())
      break;
    return;
  default:
    return;
  }
  Access->setMetadata(BarrierElidedMD, MDNode::get(Access->getContext(), {}));
}

// ZGC barrierSetC2.cpp:1066-1159. An access needs no barrier if a barrier on
// the same slot dominates it without a safepoint in between.
//
// All dominators of an access are on one chain of the dominator tree. Each path
// from a farther one to the access passes through the closest one. So if a
// safepoint can follow the closest one, it can follow all others as well, and
// only the closest one needs the walk over the CFG.
static void elideDominatedBarriers(ArrayRef<CallInst *> Accesses,
                                   ArrayRef<CallInst *> Dominators,
                                   DominatorTree &DT) {
  if (Accesses.empty())
    return;
  // Index the dominators by slot, as most accesses in a large function are to
  // other slots. An allocation covers all slots of its object.
  SmallPtrSet<Value *, 16> Allocations;
  DenseMap<std::pair<Value *, APInt>, SmallVector<CallInst *, 2>> ConstantSlots;
  DenseMap<Value *, SmallVector<CallInst *, 2>> VariableSlots;
  for (CallInst *Mem : Dominators) {
    if (isAllocation(Mem)) {
      Allocations.insert(Mem);
      continue;
    }
    APInt Offset;
    bool UnknownOffset;
    Value *Base = getBaseAndOffset(Mem, Offset, UnknownOffset);
    if (!Base)
      continue;
    if (UnknownOffset)
      VariableSlots[Base].push_back(Mem);
    else
      ConstantSlots[{Base, Offset}].push_back(Mem);
  }

  auto Dominates = [&DT](Instruction *A, Instruction *B) {
    return A->getParent() == B->getParent()
               ? A->comesBefore(B)
               : DT.dominates(A->getParent(), B->getParent());
  };
  for (CallInst *Access : Accesses) {
    APInt Offset;
    bool UnknownOffset;
    Value *Base = getBaseAndOffset(Access, Offset, UnknownOffset);
    if (!Base)
      continue;
    Instruction *Closest = nullptr;
    // For an allocation, the dominator is the statepoint itself. The interval
    // starts after it, like C2's allocation phi in the successor of the slow
    // call.
    if (Allocations.contains(Base) &&
        (!UnknownOffset || isArrayAllocation(cast<CallInst>(Base)))) {
      auto *Statepoint =
          cast<Instruction>(cast<CallInst>(Base)->getArgOperand(0));
      if (Dominates(Statepoint, Access))
        Closest = Statepoint;
    }
    const DataLayout &DL = Access->getModule()->getDataLayout();
    ArrayRef<CallInst *> SameSlot;
    if (UnknownOffset) {
      if (auto It = VariableSlots.find(Base); It != VariableSlots.end())
        SameSlot = It->second;
    } else if (auto It = ConstantSlots.find({Base, Offset});
               It != ConstantSlots.end()) {
      SameSlot = It->second;
    }
    for (CallInst *Mem : SameSlot)
      if (Dominates(Mem, Access) && (!Closest || Dominates(Closest, Mem)) &&
          (!UnknownOffset || hasSameVariableOffset(getAccessAddress(Mem),
                                                   getAccessAddress(Access),
                                                   DL)))
        Closest = Mem;
    if (Closest && !hasSafepointBetween(Closest, Access))
      elideDominatedBarrier(Access);
  }
}

// ZGC barrierSetC2.cpp:973-1003 needs only base + concrete non-negative
// offset; Cangjie's front end may emit that offset without inbounds. Such a
// GEP makes no in-object promise, so prove the slot from the allocation
// itself: the base is the gc.result of an isAllocation entry (no relocate,
// phi or select), the offset is constant, it lies past the TypeInfo pointer
// (and MArray length) and the whole reference slot ends within the exact
// allocated extent. Dominance and the no-safepoint interval are still
// checked by elideDominatedBarriers against that same allocation.
static bool isAllocationSlotStore(CallInst *Access) {
  if (Access->getIntrinsicID() != Intrinsic::cj_gcwrite_ref)
    return false;
  APInt Offset;
  bool UnknownOffset;
  auto *Alloc =
      dyn_cast_or_null<CallInst>(getBaseAndOffset(Access, Offset, UnknownOffset));
  if (!Alloc || UnknownOffset || !isAllocation(Alloc) ||
      isPlainStorage(Access))
    return false;
  const DataLayout &DL = Access->getModule()->getDataLayout();
  const uint64_t SlotBytes = DL.getPointerSize(1);
  const uint64_t HeaderBytes = isArrayAllocation(Alloc)
                                   ? CangjieRuntimeLayout::ArrayHeaderSize
                                   : CangjieRuntimeLayout::ObjectHeaderSize;
  const uint64_t Bytes = getAllocatedObjectBytes(Alloc);
  return Bytes >= HeaderBytes + SlotBytes && !Offset.isNegative() &&
         Offset.uge(HeaderBytes) && Offset.ule(Bytes - SlotBytes);
}

// ZGC zBarrierSetC2.cpp:480-552: first collect three access/dominator lists,
// then apply the common proof. Allocations only join load/store dominators.
static void analyzeDominatingBarriers(Function &F) {
  DominatorTree DT(F);
  SmallVector<CallInst *, 16> Loads, LoadDominators;
  SmallVector<CallInst *, 16> Stores, StoreDominators;
  SmallVector<CallInst *, 16> Atomics, AtomicDominators;
  // Lowering omits the domain test of an access with a heap slot annotation
  // (isHeapFieldSlot), so the annotation also permits its elision.
  auto IsHeapAccess = [&DT](CallInst *CI) {
    Value *Slot = getAccessAddress(CI);
    const Intrinsic::ID ID = CI->getIntrinsicID();
    if ((ID == Intrinsic::cj_gcread_ref || ID == Intrinsic::cj_gcwrite_ref) &&
        hasHeapSlotMetadata(CI, Slot))
      return true;
    return hasProvenHeapDestination(Slot, /*FieldOffsets=*/false,
                                    CI->getParent(), &DT);
  };
  for (Instruction &I : instructions(F)) {
    auto *CI = dyn_cast<CallInst>(&I);
    if (!CI)
      continue;
    if (isAllocation(CI)) {
      LoadDominators.push_back(CI);
      StoreDominators.push_back(CI);
      // Raw-null allocation storage is not store-good for atomic RMWs.
      continue;
    }
    switch (CI->getIntrinsicID()) {
    case Intrinsic::cj_gcread_ref:
    case Intrinsic::cj_atomic_load:
      if (IsHeapAccess(CI)) {
        Loads.push_back(CI);
        LoadDominators.push_back(CI);
      }
      break;
    case Intrinsic::cj_gcwrite_ref:
    case Intrinsic::cj_atomic_store:
      if (IsHeapAccess(CI)) {
        Stores.push_back(CI);
        LoadDominators.push_back(CI);
        StoreDominators.push_back(CI);
        AtomicDominators.push_back(CI);
      } else if (isAllocationSlotStore(CI)) {
        // Allocation-dominated candidate only; never a dominator itself.
        Stores.push_back(CI);
      }
      break;
    case Intrinsic::cj_atomic_swap:
    case Intrinsic::cj_atomic_compare_swap:
      if (IsHeapAccess(CI)) {
        Atomics.push_back(CI);
        LoadDominators.push_back(CI);
        StoreDominators.push_back(CI);
        AtomicDominators.push_back(CI);
      }
      break;
    default:
      break;
    }
  }
  elideDominatedBarriers(Loads, LoadDominators, DT);
  elideDominatedBarriers(Stores, StoreDominators, DT);
  elideDominatedBarriers(Atomics, AtomicDominators, DT);
}

enum EpochSlot : unsigned {
  ES_GCData = 0,
  ES_LoadBad = 1,
  ES_MarkBad = 2,
  ES_StoreGood = 3,
  ES_StoreBad = 4,
  ES_Count = 5
};

static Type *getEpochSlotType(Module *M, EpochSlot Slot) {
  LLVMContext &C = M->getContext();
  switch (Slot) {
  case ES_GCData:
    return PointerType::get(Type::getInt8Ty(C), 0);
  case ES_StoreBad:
    return M->getDataLayout().isLittleEndian() ? Type::getInt32Ty(C)
                                               : Type::getInt64Ty(C);
  case ES_LoadBad:
  case ES_MarkBad:
  case ES_StoreGood:
    return Type::getInt64Ty(C);
  default:
    llvm_unreachable("invalid EpochSlot");
  }
}

static uint64_t getEpochMaskOffset(EpochSlot Slot) {
  switch (Slot) {
  case ES_LoadBad:
    return ThreadGCDataABI::LoadBadMask;
  case ES_MarkBad:
    return ThreadGCDataABI::MarkBadMask;
  case ES_StoreGood:
    return ThreadGCDataABI::StoreGoodMask;
  case ES_StoreBad:
    return ThreadGCDataABI::StoreBadMask;
  default:
    llvm_unreachable("not a mask slot");
  }
}

static StringRef getEpochSlotName(EpochSlot Slot) {
  switch (Slot) {
  case ES_GCData:
    return "cj.gcdata";
  case ES_LoadBad:
    return "cj.loadbadmask";
  case ES_MarkBad:
    return "cj.markbadmask";
  case ES_StoreGood:
    return "cj.storegoodmask";
  case ES_StoreBad:
    return "cj.storebadmask";
  default:
    llvm_unreachable("invalid EpochSlot");
  }
}

struct LoweredBarrierRecord {
  enum Kind { ElidedWrite, ReadFast, StoreFast } BarrierKind;
  BasicBlock *EntryBB = nullptr;
  BasicBlock *JoinBB = nullptr;
  BasicBlock *FastTestBB = nullptr;
  BasicBlock *ReadFastArmBB = nullptr;
  BasicBlock *StoreFinishBB = nullptr;
  SmallVector<BasicBlock *, 2> SlowBBs;
  Instruction *GCDataLoad = nullptr;
  Instruction *MaskLoad = nullptr;
  EpochSlot PrimaryMaskSlot = ES_Count;
  Instruction *StoreGoodLoad = nullptr;
  Instruction *StoreSlowReload = nullptr;
  PHINode *StoreFinishGCPhi = nullptr;
  Instruction *FirstInst = nullptr;
  Instruction *LastInst = nullptr;
};

struct BarrierEpochTracker {
  SmallVector<LoweredBarrierRecord, 16> Records;
  SmallPtrSet<BasicBlock *, 16> AllSlowBBs;
  DenseMap<BasicBlock *, Instruction *> SlowBlockGCReload;
  DenseMap<Instruction *, EpochSlot> TrackedLoads;
  DenseMap<BasicBlock *, PHINode *> StoreFinishGCPhis;
  SmallPtrSet<const Instruction *, 32> KnownGCDataLoads;

  void addRecord(LoweredBarrierRecord Rec) {
    for (BasicBlock *SlowBB : Rec.SlowBBs)
      AllSlowBBs.insert(SlowBB);
    if (Rec.GCDataLoad) {
      TrackedLoads[Rec.GCDataLoad] = ES_GCData;
      KnownGCDataLoads.insert(Rec.GCDataLoad);
    }
    if (Rec.MaskLoad && Rec.PrimaryMaskSlot != ES_Count)
      TrackedLoads[Rec.MaskLoad] = Rec.PrimaryMaskSlot;
    if (Rec.StoreGoodLoad)
      TrackedLoads[Rec.StoreGoodLoad] = ES_StoreGood;
    if (Rec.StoreSlowReload) {
      SlowBlockGCReload[Rec.StoreSlowReload->getParent()] = Rec.StoreSlowReload;
      KnownGCDataLoads.insert(Rec.StoreSlowReload);
    }
    if (Rec.StoreFinishGCPhi)
      StoreFinishGCPhis[Rec.StoreFinishBB] = Rec.StoreFinishGCPhi;
    Records.push_back(std::move(Rec));
  }
};

static bool isSafeEpochIntrinsic(const CallBase *CB) {
  Intrinsic::ID ID = CB->getIntrinsicID();
  if (ID == Intrinsic::not_intrinsic)
    return false;
  if (isa<GCStatepointInst>(CB))
    return false;
  switch (ID) {
  case Intrinsic::experimental_gc_result:
  case Intrinsic::experimental_gc_relocate:
  case Intrinsic::cj_get_thread_gc_data:
  case Intrinsic::dbg_declare:
  case Intrinsic::dbg_value:
  case Intrinsic::dbg_label:
  case Intrinsic::lifetime_start:
  case Intrinsic::lifetime_end:
  case Intrinsic::assume:
  case Intrinsic::expect:
  case Intrinsic::expect_with_probability:
  case Intrinsic::prefetch:
  case Intrinsic::memcpy:
  case Intrinsic::memmove:
  case Intrinsic::memset:
    return true;
  default:
    break;
  }
  if (const Function *Callee = CB->getCalledFunction()) {
    if (Callee->getName().starts_with("llvm.cj."))
      return false;
  }
  return CB->doesNotAccessMemory() || CB->onlyReadsMemory() ||
         CB->hasFnAttr("gc-leaf-function");
}

// An Epoch Boundary is any operation that may trigger a GC phase transition or
// switch M:N carrier threads: non-gc-leaf calls, gc.statepoint, side-effecting
// or memory-writing inline asm, and barrier slow-path runtime calls. Ordinary
// scalar/heap stores never change ThreadGCData* or barrier masks.
static bool isEpochBoundary(
    const Instruction &I,
    const SmallPtrSetImpl<const Instruction *> &KnownGCDataLoads) {
  const auto *CB = dyn_cast<CallBase>(&I);
  if (!CB)
    return false;
  if (KnownGCDataLoads.contains(CB))
    return false;
  if (isa<GCStatepointInst>(CB))
    return true;
  // Direct codegen can see native calls that have yet to be wrapped.
  if (hasNativeStubTransition(*CB))
    return true;
  if (CB->isInlineAsm()) {
    const auto *IA = cast<InlineAsm>(CB->getCalledOperand());
    return IA->hasSideEffects() || !CB->onlyReadsMemory();
  }
  if (CB->getIntrinsicID() != Intrinsic::not_intrinsic)
    return !isSafeEpochIntrinsic(CB);
  return !CB->hasFnAttr("gc-leaf-function");
}

static void eraseReplacedInst(Instruction *I) {
  if (!I || !I->getParent())
    return;
  SmallVector<Instruction *, 4> Worklist;
  for (Value *Op : I->operands())
    if (auto *OpI = dyn_cast<Instruction>(Op))
      if (isa<BitCastInst>(OpI) || isa<GetElementPtrInst>(OpI))
        Worklist.push_back(OpI);
  I->eraseFromParent();
  while (!Worklist.empty()) {
    Instruction *Cur = Worklist.pop_back_val();
    if (!Cur->getParent() || !Cur->use_empty())
      continue;
    for (Value *Op : Cur->operands())
      if (auto *OpI = dyn_cast<Instruction>(Op))
        if (isa<BitCastInst>(OpI) || isa<GetElementPtrInst>(OpI))
          Worklist.push_back(OpI);
    Cur->eraseFromParent();
  }
}

// Require an extent on this exact pointer. Combining offsets through an
// unchecked chain of non-inbounds GEPs can wrap the pointer index.
static uint64_t getKnownSlotExtent(Value *Ptr, const DataLayout &DL) {
  bool CanBeNull;
  bool CanBeFreed = false;
  uint64_t Bytes = Ptr->getPointerDereferenceableBytes(DL, CanBeNull, &CanBeFreed);
  return CanBeNull || CanBeFreed ? 0 : Bytes;
}

static Value *stripRelocsAndCasts(Value *V) {
  for (unsigned Depth = 0; Depth != 32; ++Depth) {
    if (auto *Cast = dyn_cast<BitCastOperator>(V)) {
      V = Cast->getOperand(0);
    } else if (auto *Freeze = dyn_cast<FreezeInst>(V)) {
      V = Freeze->getOperand(0);
    } else if (auto *Reloc = dyn_cast<GCRelocateInst>(V)) {
      if (Reloc->getIntrinsicID() != Intrinsic::cj_gc_relocate ||
          Reloc->getBasePtr() != Reloc->getDerivedPtr())
        break;
      V = Reloc->getDerivedPtr();
    } else {
      break;
    }
  }
  return V;
}

static uint64_t getTypeInfoObjectBytes(const Value *TIVal,
                                       const DataLayout &DL) {
  const uint64_t HeaderBytes = DL.getPointerSize(1);
  if (HeaderBytes != 8)
    return 0;
  const Value *V = TIVal;
  const GlobalVariable *GV = nullptr;
  for (unsigned Depth = 0; Depth != 8; ++Depth) {
    V = V->stripPointerCasts();
    if (auto *GA = dyn_cast<GlobalAlias>(V)) {
      if (GA->isInterposable())
        return 0;
      V = GA->getAliasee();
      continue;
    }
    GV = dyn_cast<GlobalVariable>(V);
    break;
  }
  if (!GV)
    return 0;
  if (MDNode *Rel = GV->getMetadata("RelatedType")) {
    if (StructType *ST = getCJLayoutStructType(Rel)) {
      bool IsFlexibleArrayLayout =
          ST->getNumElements() == 2 &&
          isa<ArrayType>(ST->getElementType(1)) &&
          cast<ArrayType>(ST->getElementType(1))->getNumElements() == 0;
      bool IsNonClassInit = false;
      if (GV->hasDefinitiveInitializer()) {
        if (auto *Data = dyn_cast<ConstantStruct>(GV->getInitializer())) {
          if (Data->getNumOperands() > CIT_TYPE) {
            if (auto *Kind = dyn_cast<ConstantInt>(Data->getOperand(CIT_TYPE)))
              IsNonClassInit = Kind->getSExtValue() != TK_CLASS;
          }
        }
      }
      if (!IsFlexibleArrayLayout && !IsNonClassInit && ST->isSized()) {
        uint64_t Payload = DL.getTypeAllocSize(ST).getFixedValue();
        if (Payload <= UINT64_MAX - HeaderBytes)
          return HeaderBytes + Payload;
      }
    }
  }
  if (GV->hasDefinitiveInitializer()) {
    if (auto *Data = dyn_cast<ConstantStruct>(GV->getInitializer())) {
      if (Data->getNumOperands() > CIT_SIZE) {
        auto *Kind = dyn_cast<ConstantInt>(Data->getOperand(CIT_TYPE));
        auto *Size = dyn_cast<ConstantInt>(Data->getOperand(CIT_SIZE));
        if (Kind && Size && Kind->getSExtValue() == TK_CLASS &&
            !Size->isNegative() && Size->getValue().isIntN(64)) {
          uint64_t Payload = Size->getZExtValue();
          if (Payload <= UINT64_MAX - HeaderBytes)
            return HeaderBytes + Payload;
        }
      }
    }
  }
  return 0;
}

static uint64_t getTypeInfoGuardedBytes(Value *Obj, BasicBlock *AtBB,
                                        const DominatorTree &DT,
                                        const DataLayout &DL) {
  if (!AtBB)
    return 0;
  Value *CanonObj = stripRelocsAndCasts(Obj);
  DomTreeNode *Node = DT.getNode(AtBB);
  for (unsigned Depth = 0; Depth != 12 && Node && Node->getIDom();
       ++Depth, Node = Node->getIDom()) {
    BasicBlock *CurBB = Node->getBlock();
    BasicBlock *Pred = CurBB->getSinglePredecessor();
    if (!Pred)
      continue;
    auto *BI = dyn_cast<BranchInst>(Pred->getTerminator());
    if (!BI || !BI->isConditional() || BI->getSuccessor(0) == BI->getSuccessor(1))
      continue;
    auto *IC = dyn_cast<ICmpInst>(BI->getCondition());
    if (!IC)
      continue;
    bool IsEqEdge = (IC->getPredicate() == ICmpInst::ICMP_EQ &&
                     BI->getSuccessor(0) == CurBB) ||
                    (IC->getPredicate() == ICmpInst::ICMP_NE &&
                     BI->getSuccessor(1) == CurBB);
    if (!IsEqEdge)
      continue;
    for (unsigned Side = 0; Side < 2; ++Side) {
      auto *LI = dyn_cast<LoadInst>(IC->getOperand(Side));
      if (!LI || !LI->isSimple())
        continue;
      if (stripRelocsAndCasts(LI->getPointerOperand()) != CanonObj)
        continue;
      if (uint64_t Bytes =
              getTypeInfoObjectBytes(IC->getOperand(1 - Side), DL))
        return Bytes;
    }
  }
  return 0;
}

static bool isGEPInBoundedObject(GEPOperator *GEP, uint64_t ObjBytes,
                                 const DataLayout &DL) {
  const uint64_t SlotBytes = DL.getPointerSize(1);
  if (ObjBytes < SlotBytes)
    return false;
  APInt Offset(DL.getIndexTypeSizeInBits(GEP->getType()), 0);
  if (GEP->accumulateConstantOffset(DL, Offset))
    return !Offset.isNegative() && Offset.ule(ObjBytes - SlotBytes);
  // Also recognize single-index GEPs selecting between two in-bounds constants
  // (e.g. EqualityConstraint::execute selecting field 2 or 3).
  if (GEP->getNumIndices() == 1) {
    if (auto *Sel = dyn_cast<SelectInst>(GEP->getOperand(1))) {
      auto *C1 = dyn_cast<ConstantInt>(Sel->getTrueValue());
      auto *C2 = dyn_cast<ConstantInt>(Sel->getFalseValue());
      Type *ElemTy = GEP->getSourceElementType();
      if (C1 && C2 && ElemTy->isSized()) {
        uint64_t Stride = DL.getTypeAllocSize(ElemTy).getFixedValue();
        auto Fits = [&](const ConstantInt *C) {
          if (C->isNegative() || !C->getValue().isIntN(64))
            return false;
          uint64_t Idx = C->getZExtValue();
          return Stride == 0 ||
                 (Idx <= (ObjBytes - SlotBytes) / Stride);
        };
        return Fits(C1) && Fits(C2);
      }
    }
  }
  return false;
}

// An allocation lies wholly inside or wholly outside the published ZGC
// reservations: a stack, global or native object never shares pages with the
// heap. Two slots reached from one SSA pointer through bitcasts and inbounds
// GEPs address the same allocation (the rule hasHeapAllocationOrigin already
// applies to allocation results), so they share one slot domain. The key is
// the slot address, never the barrier's owner operand.
static Value *getSlotDomainKey(Value *Slot, const DataLayout &DL,
                               BasicBlock *AtBB = nullptr,
                               const DominatorTree *DT = nullptr) {
  for (unsigned Depth = 0; Depth != 32; ++Depth) {
    if (auto *GEP = dyn_cast<GEPOperator>(Slot)) {
      if (!GEP->isInBounds()) {
        bool ProvenInObject = false;
        APInt Offset(DL.getIndexTypeSizeInBits(GEP->getType()), 0);
        if (GEP->accumulateConstantOffset(DL, Offset) && !Offset.isNegative() &&
            (Offset.isZero() ||
             Offset.ult(getKnownSlotExtent(GEP->getPointerOperand(), DL)))) {
          ProvenInObject = true;
        } else if (AtBB && DT) {
          if (uint64_t ObjBytes = getTypeInfoGuardedBytes(
                  GEP->getPointerOperand(), AtBB, *DT, DL))
            ProvenInObject = isGEPInBoundedObject(GEP, ObjBytes, DL);
        }
        if (!ProvenInObject)
          break;
      }
      Slot = GEP->getPointerOperand();
    } else if (auto *Cast = dyn_cast<BitCastOperator>(Slot)) {
      Slot = Cast->getOperand(0);
    } else if (auto *Reloc = dyn_cast<GCRelocateInst>(Slot)) {
      // Relocating an object preserves heap membership. Reuse only the i1
      // domain decision: the barrier still uses the relocated slot and the
      // current thread's masks. Do not infer an interior pointer's domain
      // from its relocation base.
      if (Reloc->getIntrinsicID() != Intrinsic::cj_gc_relocate ||
          Reloc->getBasePtr() != Reloc->getDerivedPtr())
        break;
      Slot = Reloc->getDerivedPtr();
    } else {
      break;
    }
  }
  return Slot;
}

// Look through merges of the same receiver before and after calls, including
// loop backedges. Require one concrete entry argument. A different object,
// an interior relocation or a cycle without an entry cannot supply a key.
static Argument *getRelocatedReceiver(Value *V) {
  SmallVector<Value *, 8> Worklist{V};
  SmallPtrSet<Value *, 16> Seen;
  Argument *Receiver = nullptr;
  while (!Worklist.empty()) {
    Value *Current = Worklist.pop_back_val();
    if (!Seen.insert(Current).second)
      continue;
    if (Seen.size() > 32)
      return nullptr;
    if (auto *Phi = dyn_cast<PHINode>(Current)) {
      append_range(Worklist, Phi->incoming_values());
    } else if (auto *Reloc = dyn_cast<GCRelocateInst>(Current)) {
      if (Reloc->getIntrinsicID() != Intrinsic::cj_gc_relocate ||
          Reloc->getBasePtr() != Reloc->getDerivedPtr())
        return nullptr;
      Worklist.push_back(Reloc->getDerivedPtr());
    } else {
      if (!isa<Argument>(Current) || (Receiver && Receiver != Current))
        return nullptr;
      Receiver = cast<Argument>(Current);
    }
  }
  return Receiver;
}

// The run-time domain decision of a lowered access, for the accesses to the
// same object that it dominates. Join is the block every arm of the leader
// re-enters; Plain is its accessor arm. The table of reservations is fixed
// after startup and the key is one SSA value, so the decision also survives
// calls and safepoints: only the masks are GC-phase state, not the domain.
struct SlotDomainCache {
  struct Decision {
    BasicBlock *Join = nullptr;
    BasicBlock *Plain = nullptr;
    PHINode *InHeap = nullptr;
  };
  DenseMap<CallInst *, CallInst *> LeaderOf;
  DenseMap<CallInst *, Decision> Decisions;
  DenseMap<CallInst *, Value *> LoopDomains;
  DenseMap<CallInst *, Value *> InteriorHits;
  DenseMap<CallInst *, FirstReservation> SharedRanges;
  SmallPtrSet<CallInst *, 8> ReceiverReads;
  bool CompareBounds = false;

  void record(CallInst *CI, BasicBlock *Join, BasicBlock *Plain) {
    Decision D;
    D.Join = Join;
    D.Plain = Plain;
    Decisions[CI] = D;
  }

  // Must run while Join still has a non-phi instruction to insert before.
  Value *lookup(CallInst *CI) {
    if (Value *Domain = LoopDomains.lookup(CI))
      return Domain;
    auto L = LeaderOf.find(CI);
    if (L == LeaderOf.end())
      return nullptr;
    auto It = Decisions.find(L->second);
    if (It == Decisions.end())
      return nullptr;
    Decision &D = It->second;
    if (!D.InHeap) {
      // The iterator places the phi ahead of debug records on that instruction.
      BasicBlock::iterator At = D.Join->getFirstNonPHIIt();
      if (At == D.Join->end())
        return nullptr;
      LLVMContext &Ctx = D.Join->getContext();
      D.InHeap = PHINode::Create(Type::getInt1Ty(Ctx), pred_size(D.Join),
                                 "cj.inheap.known", At);
      for (BasicBlock *Pred : predecessors(D.Join))
        D.InHeap->addIncoming(ConstantInt::getBool(Ctx, Pred != D.Plain), Pred);
    }
    return D.InHeap;
  }
};

// A varying inbounds slot shares its allocation with the base, but the base
// can be one past it. Strict interior membership proves a heap hit even in
// that case. On a miss, test the actual slot at the access, including the
// first reservation. Only the table loads and arithmetic are speculative.
static Value *getLoopInteriorHit(Loop &L, BasicBlock *Pre, Value *Key,
                                 Value *Slot) {
  auto *GEP = dyn_cast<GetElementPtrInst>(Slot);
  if (!GEP || !GEP->isInBounds() || GEP->getPointerOperand() != Key ||
      !L.contains(GEP) || GEP->hasAllConstantIndices())
    return nullptr;

  // Statepoint rewriting can rematerialize a constant payload offset
  // inside the loop. Check the payload itself, never the owner of a
  // non-inbounds GEP.
  Value *Initial = Key;
  auto *Phi = dyn_cast<PHINode>(Key);
  if (Phi && Phi->getParent() == L.getHeader()) {
    // A managed array read followed by a poll commonly has a separate
    // payload phi. Cache only a numeric interval inside reservation zero.
    if (GEP->getParent() != L.getHeader())
      return nullptr;
    Initial = Phi->getIncomingValueForBlock(Pre);
    auto *Payload = dyn_cast<GetElementPtrInst>(Initial);
    if (!Payload || !Payload->hasAllConstantIndices())
      return nullptr;
    auto *Read = dyn_cast<IntrinsicInst>(Payload->getPointerOperand());
    if (!Read || Read->getIntrinsicID() != Intrinsic::cj_gcread_ref)
      return nullptr;
  } else if (!L.isLoopInvariant(Key)) {
    auto *Payload = dyn_cast<GetElementPtrInst>(Key);
    if (!Payload || !Payload->hasOneUse() || !Payload->hasAllConstantIndices() ||
        !L.isLoopInvariant(Payload->getPointerOperand()))
      return nullptr;
    Payload->moveBefore(Pre->getTerminator());
  }

  // The comparison and the slot must use the same base even for undef.
  IRBuilder<> B(Pre->getTerminator());
  Value *Base = B.CreateFreeze(Initial, "cj.loop.base");
  Value *Addr = B.CreatePtrToInt(Base, B.getInt64Ty());
  Module *M = Pre->getModule();
  Value *Start = loadFirstHeapBound(B, M, "g_cjHeapRangeStart");
  Value *End = loadFirstHeapBound(B, M, "g_cjHeapRangeEnd");
  // Compare 64-byte intervals so that the invalid key (-1) is unreachable
  // after the logical shift. Exclude both boundary intervals, even for an
  // empty or unaligned reservation. A move outside the cached interval
  // rechecks the actual slot. No pre-poll pointer is dereferenced.
  constexpr unsigned Shift = 6;
  if (Initial != Key) {
    Addr = B.CreateLShr(Addr, Shift);
    Start = B.CreateLShr(Start, Shift);
    End = B.CreateLShr(End, Shift);
  }
  Value *Hit = B.CreateAnd(B.CreateICmpUGT(Addr, Start),
                           B.CreateICmpULT(Addr, End), "cj.loop.interior");
  if (Initial != Key) {
    Value *Cached = B.CreateSelect(Hit, Addr, B.getInt64(-1), "cj.loop.key");
    B.SetInsertPoint(GEP);
    Base = B.CreateFreeze(Key, "cj.loop.current");
    Value *Current = B.CreatePtrToInt(Base, B.getInt64Ty());
    Hit = B.CreateICmpEQ(B.CreateLShr(Current, Shift), Cached, "cj.loop.hit");
  }
  GEP->setOperand(0, Base);
  return Hit;
}

static Value *getRelocatedLoopOwner(PHINode *Phi, Loop &L, BasicBlock *Pre) {
  Value *Initial = Phi->getIncomingValueForBlock(Pre);
  if (!Initial)
    return nullptr;
  SmallVector<Value *, 8> Worklist;
  for (unsigned I = 0, E = Phi->getNumIncomingValues(); I != E; ++I) {
    if (Phi->getIncomingBlock(I) == Pre)
      continue;
    Worklist.push_back(Phi->getIncomingValue(I));
  }
  if (Worklist.empty())
    return nullptr;
  SmallPtrSet<Value *, 16> Seen;
  Seen.insert(Phi);
  while (!Worklist.empty()) {
    Value *Cur = Worklist.pop_back_val();
    if (Cur == Phi)
      continue;
    if (!Seen.insert(Cur).second)
      continue;
    if (Seen.size() > 32)
      return nullptr;
    auto *Inst = dyn_cast<Instruction>(Cur);
    if (!Inst || !L.contains(Inst))
      return nullptr;
    if (auto *InnerPhi = dyn_cast<PHINode>(Inst)) {
      append_range(Worklist, InnerPhi->incoming_values());
    } else if (auto *Reloc = dyn_cast<GCRelocateInst>(Inst)) {
      if (Reloc->getIntrinsicID() != Intrinsic::cj_gc_relocate ||
          Reloc->getBasePtr() != Reloc->getDerivedPtr())
        return nullptr;
      Worklist.push_back(Reloc->getDerivedPtr());
    } else {
      return nullptr;
    }
  }
  return Initial;
}

static bool isSafepointPoll(const GCStatepointInst *SP) {
  const Function *Callee = SP->getActualCalledFunction();
  if (!Callee)
    return false;
  return Callee->getName() == SafepointStub || Callee->isCangjieSafePoint();
}

static bool isVersionableReferenceLoop(
    Loop &L, const SmallPtrSetImpl<const CallInst *> &Reads) {
  if (!L.isInnermost() || L.getNumBlocks() < 1 || L.getNumBlocks() > 24 ||
      !L.isSafeToClone())
    return false;
  Function *F = L.getHeader()->getParent();
  if (F->hasMinSize() || F->hasOptSize())
    return false;
  unsigned Size = 0;
  for (BasicBlock *BB : L.blocks()) {
    if (BB->isEHPad() || BB->hasAddressTaken() ||
        !isa<BranchInst>(BB->getTerminator()))
      return false;
    for (Instruction &I : *BB) {
      if (++Size > 192)
        return false;
      // formLCSSA skips token-typed values (LCSSA.cpp:382-383); cloning a loop
      // with a live-out token (e.g. a safepoint statepoint used by an exit
      // gc.relocate) would violate SSA dominance.
      if (I.getType()->isTokenTy()) {
        for (const User *U : I.users()) {
          auto *UI = dyn_cast<Instruction>(U);
          if (!UI || !L.contains(UI))
            return false;
        }
      }
      if (auto *CB = dyn_cast<CallBase>(&I)) {
        if (Reads.contains(dyn_cast<CallInst>(CB)) ||
            isa<DbgInfoIntrinsic>(CB) || isa<GCRelocateInst>(CB))
          continue;
        if (isa<IntrinsicInst>(CB) && CB->doesNotAccessMemory())
          continue;
        if (auto *SP = dyn_cast<GCStatepointInst>(CB))
          if (isSafepointPoll(SP))
            continue;
        return false;
      }
      if (auto *SI = dyn_cast<StoreInst>(&I)) {
        if (SI->isVolatile() || SI->isAtomic())
          return false;
        continue;
      }
      if (I.mayWriteToMemory())
        return false;
    }
  }
  return true;
}

// Emit a loop-invariant strict-interior reservation check in Pre for a
// relocated loop-header owner PHI whose payload GEP adds a small non-negative
// constant offset (< 64 bytes). Freezing the preheader owner and requiring
// (Start >> 6) < (Addr >> 6) and (Addr >> 6) + 1 < (End >> 6) never overflows
// and strictly guarantees both BaseOwner and BaseOwner + ConstOff lie inside
// reservation zero on entry; ZGC relocation preserves heap membership.
static Value *emitRelocatedOwnerInteriorHit(BasicBlock *Pre, PHINode *OwnerPhi,
                                            Value *InitialOwner) {
  IRBuilder<> B(Pre->getTerminator());
  Value *BaseOwner = B.CreateFreeze(InitialOwner, "cj.loop.owner");
  for (unsigned I = 0, E = OwnerPhi->getNumIncomingValues(); I != E; ++I)
    if (OwnerPhi->getIncomingBlock(I) == Pre)
      OwnerPhi->setIncomingValue(I, BaseOwner);
  constexpr unsigned Shift = 6;
  Value *Addr = B.CreateLShr(B.CreatePtrToInt(BaseOwner, B.getInt64Ty()), Shift);
  Module *M = Pre->getModule();
  Value *Start = B.CreateLShr(loadFirstHeapBound(B, M, "g_cjHeapRangeStart"),
                              Shift);
  Value *End = B.CreateLShr(loadFirstHeapBound(B, M, "g_cjHeapRangeEnd"),
                            Shift);
  Value *Next = B.CreateAdd(Addr, B.getInt64(1));
  return B.CreateAnd(B.CreateICmpUGT(Addr, Start), B.CreateICmpULT(Next, End),
                     "cj.loop.interior");
}

// The frozen payload lies strictly inside a reservation on the hot edge.
// All inbounds slots in this chunk therefore use the heap barrier. On a
// miss leave the cloned read for doLowering: CJ_MCC_ReadRefField checks the
// actual slot, including secondary reservations and non-heap storage.
static void versionReferenceScan(Loop &L, Value *Hit) {
  BasicBlock *Pre = L.getLoopPreheader();
  Function *F = Pre->getParent();
  BasicBlock *Fast = Pre->splitBasicBlock(Pre->getTerminator(), "scan.heap");
  ValueToValueMapTy Map;
  SmallVector<BasicBlock *, 16> Copies;
  auto Clone = [&](BasicBlock *BB) {
    BasicBlock *Copy = CloneBasicBlock(BB, Map, ".fallback", F);
    Map[BB] = Copy;
    Copies.push_back(Copy);
  };
  Clone(Fast);
  for (BasicBlock *BB : L.blocks())
    Clone(BB);
  remapInstructionsInBlocks(Copies, Map);
  for (BasicBlock *Copy : Copies)
    for (Instruction &I : *Copy)
      if (auto *II = dyn_cast<IntrinsicInst>(&I))
        if (II->getIntrinsicID() == Intrinsic::cj_gcread_ref)
          II->addFnAttr(Attribute::Cold);

  SmallVector<Loop::Edge, 8> Edges;
  L.getExitEdges(Edges);
  for (const auto &Edge : Edges)
    for (PHINode &PN : Edge.second->phis()) {
      Value *V = PN.getIncomingValueForBlock(Edge.first);
      Value *Copy = Map.lookup(V);
      PN.addIncoming(Copy ? Copy : V, cast<BasicBlock>(Map.lookup(Edge.first)));
    }
  Pre->getTerminator()->eraseFromParent();
  IRBuilder<> B(Pre);
  B.CreateCondBr(Hit, Fast, Copies.front(),
                 MDBuilder(F->getContext()).createBranchWeights(2000, 1));
}

// Pair each reference access with the nearest dominating access to the same
// object. A statically proven leader proves its follower (no CFG change); an
// unproven leader lends its run-time decision. The leader dominates in the
// CFG that precedes barrier lowering, which only splits blocks around each
// access and rejoins, so the leader's join still dominates the follower.
static void analyzeSlotDomainLeaders(
    Function &F, const SetVector<CallInst *> &Barriers,
    const SmallPtrSetImpl<const CallInst *> &CompactBarriers,
    SmallPtrSetImpl<CallInst *> &HeapSlots, SlotDomainCache &Domains) {
  DenseMap<Value *, SmallVector<CallInst *, 4>> Seen;
  DenseMap<Value *, GetElementPtrInst *> Payloads;
  std::optional<DominatorTree> DT;
  std::optional<LoopInfo> LI;
  MapVector<std::pair<Instruction *, Value *>, SmallVector<CallInst *, 2>> Hoist;
  struct LoopProbeGroup {
    SmallVector<CallInst *, 4> Probes;
    bool IndexedHeaderRead = false;
  };
  MapVector<BasicBlock *, LoopProbeGroup> LoopProbes;
  SmallVector<CallInst *, 8> ReadProbes;
  struct VersionGroup {
    enum ModeKind { InvariantPayload, RelocatedOwner } Mode = InvariantPayload;
    Value *BaseKey = nullptr;
    Value *InitialOwner = nullptr;
    SmallVector<CallInst *, 4> Reads;
    bool Valid = true;
  };
  MapVector<Loop *, VersionGroup> VersionCandidates;
  const DataLayout &DL = F.getParent()->getDataLayout();
  if (!Barriers.empty())
    DT.emplace(F);
  SmallPtrSet<CallInst *, 16> CheckedBarriers;
  for (CallInst *CI : Barriers) {
    if (!CI->getParent() || CompactBarriers.contains(CI))
      continue;
    const unsigned ID = CI->getIntrinsicID();
    const bool Read = ID == Intrinsic::cj_gcread_ref ||
                      ID == Intrinsic::cj_gcread_weakref;
    if (!Read && ID != Intrinsic::cj_gcwrite_ref)
      continue;
    Value *Slot = ID == Intrinsic::cj_gcread_weakref
                      ? CI->getArgOperand(GCReadRef::FieldPtr)
                      : getPointerArg(CI);
    Value *Key = getSlotDomainKey(Slot, DL, CI->getParent(),
                                  DT ? &*DT : nullptr);
    if (!isa<Instruction>(Key) && !isa<Argument>(Key))
      continue;
    if (!HeapSlots.count(CI) && Key != Slot &&
        hasProvenHeapDestination(Key, /*FieldOffsets=*/true, CI->getParent(),
                                 DT ? &*DT : nullptr))
      HeapSlots.insert(CI);
    // Only these accesses receive a domain branch from the fast-path lowering.
    const bool Elided = CI->getMetadata(BarrierElidedMD) != nullptr;
    const bool Checked =
        !Elided && (Read || storeStrength(CI) != GCWriteRef::Unknown);
    // Canonicalize for dominance lookup only. Preheader insertion still
    // requires the original SSA value.
    Value *LookupKey = Key;
    auto *Field = dyn_cast<GetElementPtrInst>(Slot);
    if (Field && Field->isInBounds() && Field->hasAllConstantIndices()) {
      Value *Base = Field->getPointerOperand();
      if (Argument *Receiver = getRelocatedReceiver(Base)) {
        LookupKey = Receiver;
        if (ID == Intrinsic::cj_gcread_ref && Base == getBaseObj(CI))
          Domains.ReceiverReads.insert(CI);
      }
    }
    // Statepoint rewriting rematerializes the same payload GEP for separate
    // element accesses. Match the complete expression because a non-inbounds
    // payload need not share its owner's domain.
    if (auto *GEP = dyn_cast<GetElementPtrInst>(Key)) {
      if (!GEP->isInBounds() && GEP->hasAllConstantIndices()) {
        auto *&First = Payloads[GEP->getPointerOperand()];
        if (!First)
          First = GEP;
        else if (First->getSourceElementType() == GEP->getSourceElementType() &&
                 First->isIdenticalTo(GEP))
          LookupKey = First;
      }
    }
    SmallVectorImpl<CallInst *> &Earlier = Seen[LookupKey];
    CallInst *Leader = nullptr;
    if (!Earlier.empty() && !HeapSlots.count(CI)) {
      if (DT->isReachableFromEntry(CI->getParent())) {
        unsigned Budget = 16;
        for (CallInst *Prev : reverse(Earlier)) {
          if (DT->dominates(Prev, CI)) {
            Leader = Prev;
            break;
          }
          if (!--Budget)
            break;
        }
      }
    }
    if (Leader) {
      if (HeapSlots.count(Leader)) {
        HeapSlots.insert(CI);
      } else if (Checked) {
        if (Value *LD = Domains.LoopDomains.lookup(Leader)) {
          Domains.LoopDomains[CI] = LD;
        } else {
          // Resolve the root before inserting: the insertion may rehash.
          auto Root = Domains.LeaderOf.find(Leader);
          CallInst *RootLeader =
              Root != Domains.LeaderOf.end() ? Root->second : Leader;
          Domains.LeaderOf[CI] = RootLeader;

          // Reuse the preheader hit directly for strong array reads. This
          // avoids carrying the leader's merged domain flag around an
          // unrolled loop. On a miss CJ_MCC_ReadRefField classifies the actual
          // slot, including other heap reservations. Weak reads and stores
          // still need the exact domain. Keep the frozen base common to the
          // test and both inbounds GEPs, even for an undef input.
          Value *Hit = Domains.InteriorHits.lookup(RootLeader);
          auto *GEP = dyn_cast<GetElementPtrInst>(Slot);
          if (Hit && ID == Intrinsic::cj_gcread_ref && GEP &&
              GEP->isInBounds() && GEP->getPointerOperand() == Key &&
              DT->dominates(cast<Instruction>(Hit), GEP)) {
            auto *First = cast<GetElementPtrInst>(
                RootLeader->getArgOperand(GCReadRef::FieldPtr));
            auto *Base = dyn_cast<FreezeInst>(First->getPointerOperand());
            if (Base && Base->getOperand(0) == Key) {
              GEP->setOperand(0, Base);
              Domains.LoopDomains[CI] = Hit;
            }
          }
        }
      }
    } else if (!HeapSlots.count(CI) && Checked &&
               isa<GEPOperator>(Slot->stripPointerCasts()) &&
               DT->isReachableFromEntry(CI->getParent())) {
      // A reference loaded from a heap slot (without !untrusted_ref, or with
      // !untrusted_ref proven non-null at CI) cannot point to a stack-promoted
      // or @local object. Propagate the dominating producer's run-time
      // heap-domain decision along in-object chains: true -> fast heap barrier;
      // false -> general runtime accessor fallback (which handles both stack
      // and heap slots soundly).
      Value *Origin = stripRelocsAndCasts(Key);
      if (auto *Prod = dyn_cast<CallInst>(Origin)) {
        unsigned ProdID = Prod->getIntrinsicID();
        if ((ProdID == Intrinsic::cj_gcread_ref ||
             ProdID == Intrinsic::cj_gcread_weakref) &&
            Prod != CI &&
            (!Prod->getMetadata(LLVMContext::MD_untrusted_ref) ||
             (CJUntrustedNonNullHeap &&
              isProvenNonNullAt(Key, CI->getParent(), /*FromPred=*/nullptr,
                                *DT))) &&
            !CompactBarriers.contains(Prod) && DT->dominates(Prod, CI)) {
          Value *ProdSlot = ProdID == Intrinsic::cj_gcread_weakref
                                ? Prod->getArgOperand(GCReadRef::FieldPtr)
                                : getPointerArg(Prod);
          if (!hasProvenNonHeapDestination(ProdSlot)) {
            if (HeapSlots.count(Prod) || Prod->getMetadata(BarrierElidedMD)) {
              HeapSlots.insert(CI);
            } else if (Value *LD = Domains.LoopDomains.lookup(Prod)) {
              Domains.LoopDomains[CI] = LD;
              Leader = Prod;
            } else if (CheckedBarriers.contains(Prod)) {
              auto Root = Domains.LeaderOf.find(Prod);
              CallInst *RootLeader =
                  Root != Domains.LeaderOf.end() ? Root->second : Prod;
              Domains.LeaderOf[CI] = RootLeader;
              Leader = RootLeader;
            }
          }
        }
      }
    }
    if (HeapSlots.count(CI) || Checked) {
      Earlier.push_back(CI);
      if (Checked && !HeapSlots.count(CI))
        CheckedBarriers.insert(CI);
    }

    // A single header access may execute on every iteration. Classify its
    // invariant address once. If checking the base in place of the slot,
    // exclude one-past bases by requiring one dereferenceable byte.
    if (!Checked || Leader || HeapSlots.count(CI))
      continue;
    if (!DT)
      DT.emplace(F);
    if (!LI)
      LI.emplace(*DT);
    Loop *L = LI->getLoopFor(CI->getParent());
    if (!L) {
      if (Read && (ReadProbes.empty() || DT->dominates(ReadProbes.front(), CI)))
        ReadProbes.push_back(CI);
      continue;
    }
    BasicBlock *Pre = L->getLoopPreheader();
    if (!Pre || !isa<BranchInst>(Pre->getTerminator()))
      continue;

    if (L->getHeader() != CI->getParent() || !L->isLoopInvariant(Key) ||
        (Key != Slot && !getKnownSlotExtent(Key, DL))) {
      if (Read) {
        if (Value *Hit = getLoopInteriorHit(*L, Pre, Key, Slot)) {
          Domains.InteriorHits[CI] = Hit;
          continue;
        }
      }
      auto *GEP = dyn_cast<GetElementPtrInst>(Slot);
      if (!GEP || L->isLoopInvariant(GEP))
        continue;
      if (GEP->hasAllConstantIndices()) {
        LoopProbes[Pre].Probes.push_back(CI);
      } else if (Read && GEP->isInBounds() && CI->getParent() == L->getHeader() &&
                 GEP->getPointerOperand() == Key && !L->isLoopInvariant(Key)) {
        // The payload can be a phi itself or be rematerialized from an
        // owner phi after each poll. Only share reservation bounds, never
        // the result of classifying a previous address.
        auto *Payload = dyn_cast<GetElementPtrInst>(Key);
        bool Rematerialized = Payload && Payload->hasAllConstantIndices() &&
                              isa<PHINode>(Payload->getPointerOperand());
        if ((isa<PHINode>(Key) || Rematerialized) &&
            llvm::all_of(Key->users(), [&](User *U) {
              return U == GEP || !L->contains(cast<Instruction>(U));
            })) {
          LoopProbes[Pre].Probes.push_back(CI);
          LoopProbes[Pre].IndexedHeaderRead = true;
        }
      }
      continue;
    }
    if (llvm::all_of(make_range(CI->getParent()->begin(), CI->getIterator()),
                     [](Instruction &I) {
                       return isGuaranteedToTransferExecutionToSuccessor(&I);
                     }))
      Hoist[{Pre->getTerminator(), Key}].push_back(CI);
  }
  // Identify innermost loops whose reference reads all index a single
  // loop-invariant or purely-relocated heap base, and version the loop on a
  // preheader strict-interior check before emitting shared bounds or hoists.
  if (!F.hasMinSize() && !F.hasOptSize()) {
    if (!DT)
      DT.emplace(F);
    if (!LI)
      LI.emplace(*DT);
  }
  if (LI && !LI->empty() && !F.hasMinSize() && !F.hasOptSize()) {
    for (CallInst *CI : Barriers) {
      if (!CI->getParent() || CompactBarriers.contains(CI) ||
          HeapSlots.count(CI) || CI->getMetadata(BarrierElidedMD))
        continue;
      Loop *L = LI->getLoopFor(CI->getParent());
      if (!L || !L->isInnermost())
        continue;
      auto &Group = VersionCandidates[L];
      if (!Group.Valid)
        continue;
      if (CI->getIntrinsicID() != Intrinsic::cj_gcread_ref) {
        Group.Valid = false;
        continue;
      }
      BasicBlock *Pre = L->getLoopPreheader();
      if (!Pre || !isa<BranchInst>(Pre->getTerminator())) {
        Group.Valid = false;
        continue;
      }
      Value *Slot = getPointerArg(CI);
      auto *GEP = dyn_cast<GetElementPtrInst>(Slot);
      if (!GEP || !GEP->isInBounds() || !L->contains(GEP) ||
          GEP->hasAllConstantIndices()) {
        Group.Valid = false;
        continue;
      }
      Value *Key = GEP->getPointerOperand();
      // If getLoopInteriorHit already wrapped the loop-invariant base in a
      // freeze in Pre, unwrap it so all reads in L share one BaseKey.
      Value *UnwrappedKey = Key;
      if (auto *FI = dyn_cast<FreezeInst>(Key))
        if (FI->getParent() == Pre)
          UnwrappedKey = FI->getOperand(0);
      VersionGroup::ModeKind Mode;
      Value *BaseKey = nullptr;
      Value *InitialOwner = nullptr;
      if (L->isLoopInvariant(UnwrappedKey)) {
        Mode = VersionGroup::InvariantPayload;
        BaseKey = UnwrappedKey;
      } else if (auto *Payload = dyn_cast<GetElementPtrInst>(UnwrappedKey)) {
        if (!Payload->hasAllConstantIndices()) {
          Group.Valid = false;
          continue;
        }
        if (Payload->hasOneUse() &&
            L->isLoopInvariant(Payload->getPointerOperand())) {
          Mode = VersionGroup::InvariantPayload;
          BaseKey = Payload;
        } else {
          APInt ConstOff(DL.getIndexTypeSizeInBits(Payload->getType()), 0);
          auto *OwnerPhi = dyn_cast<PHINode>(Payload->getPointerOperand());
          if (!OwnerPhi || OwnerPhi->getParent() != L->getHeader() ||
              !Payload->accumulateConstantOffset(DL, ConstOff) ||
              ConstOff.isNegative() || !ConstOff.ult(64)) {
            Group.Valid = false;
            continue;
          }
          InitialOwner = getRelocatedLoopOwner(OwnerPhi, *L, Pre);
          if (!InitialOwner) {
            Group.Valid = false;
            continue;
          }
          Mode = VersionGroup::RelocatedOwner;
          BaseKey = OwnerPhi;
        }
      } else {
        Group.Valid = false;
        continue;
      }
      if (Group.Reads.empty()) {
        Group.Mode = Mode;
        Group.BaseKey = BaseKey;
        Group.InitialOwner = InitialOwner;
      } else if (Group.Mode != Mode || Group.BaseKey != BaseKey) {
        Group.Valid = false;
        continue;
      }
      Group.Reads.push_back(CI);
    }
  }

  struct VersionPlan {
    Loop *L;
    Value *Hit;
    SmallVector<CallInst *, 4> Reads;
  };
  SmallVector<VersionPlan, 4> Plans;
  SmallPtrSet<const CallInst *, 16> VersionedReads;
  DenseMap<PHINode *, Value *> RelocatedOwnerHits;
  auto HoistRelocatedOwnerHit = [&](Loop *StartL, BasicBlock *StartPre,
                                    PHINode *StartPhi,
                                    Value *StartInit) -> Value * {
    // Walk up enclosing loops while the owner PHI remains a purely-relocated
    // same-object chain so the interior check is hoisted once outside all
    // enclosing loops (e.g. shared across strip-mined & sibling inner loops).
    PHINode *RootPhi = StartPhi;
    Value *RootInit = StartInit;
    BasicBlock *RootPre = StartPre;
    Loop *CurL = StartL;
    while (Loop *ParentL = CurL->getParentLoop()) {
      BasicBlock *ParentPre = ParentL->getLoopPreheader();
      auto *OuterPhi = dyn_cast<PHINode>(RootInit);
      if (!ParentPre || !isa<BranchInst>(ParentPre->getTerminator()) ||
          !OuterPhi || OuterPhi->getParent() != ParentL->getHeader())
        break;
      Value *OuterInit = getRelocatedLoopOwner(OuterPhi, *ParentL, ParentPre);
      if (!OuterInit)
        break;
      RootPhi = OuterPhi;
      RootInit = OuterInit;
      RootPre = ParentPre;
      CurL = ParentL;
    }
    Value *&CachedHit = RelocatedOwnerHits[RootPhi];
    if (!CachedHit)
      CachedHit = emitRelocatedOwnerInteriorHit(RootPre, RootPhi, RootInit);
    return CachedHit;
  };
  for (auto &Entry : VersionCandidates) {
    Loop *L = Entry.first;
    VersionGroup &Group = Entry.second;
    if (!Group.Valid || Group.Reads.empty())
      continue;
    SmallPtrSet<const CallInst *, 8> LoopReadSet(Group.Reads.begin(),
                                                 Group.Reads.end());
    if (!isVersionableReferenceLoop(*L, LoopReadSet))
      continue;
    BasicBlock *Pre = L->getLoopPreheader();
    Value *Hit = nullptr;
    if (Group.Mode == VersionGroup::InvariantPayload) {
      // If the invariant payload derives from a relocated owner PHI in an
      // enclosing loop (such as a strip-mined chunk header), prefer hoisting
      // the reservation check out of all enclosing relocated-owner loops over
      // an inner-preheader InteriorHit.
      if (auto *Payload = dyn_cast<GetElementPtrInst>(Group.BaseKey)) {
        Loop *ParentL = L->getParentLoop();
        BasicBlock *ParentPre =
            ParentL ? ParentL->getLoopPreheader() : nullptr;
        auto *OwnerPhi = dyn_cast<PHINode>(Payload->getPointerOperand());
        APInt ConstOff(DL.getIndexTypeSizeInBits(Payload->getType()), 0);
        if (ParentL && ParentPre &&
            isa<BranchInst>(ParentPre->getTerminator()) && OwnerPhi &&
            OwnerPhi->getParent() == ParentL->getHeader() &&
            Payload->hasAllConstantIndices() &&
            Payload->accumulateConstantOffset(DL, ConstOff) &&
            !ConstOff.isNegative() && ConstOff.ult(64)) {
          if (Value *ParentInit =
                  getRelocatedLoopOwner(OwnerPhi, *ParentL, ParentPre))
            Hit = HoistRelocatedOwnerHit(ParentL, ParentPre, OwnerPhi,
                                         ParentInit);
        }
      }
      // Reuse a preheader InteriorHit already created for the first read if any.
      if (!Hit) {
        for (CallInst *CI : Group.Reads) {
          Value *Existing = Domains.InteriorHits.lookup(CI);
          if (Existing && L->isLoopInvariant(Existing)) {
            Hit = Existing;
            auto *FirstGEP = cast<GetElementPtrInst>(getPointerArg(CI));
            Value *FrozenBase = FirstGEP->getPointerOperand();
            for (CallInst *Other : Group.Reads)
              cast<GetElementPtrInst>(getPointerArg(Other))
                  ->setOperand(0, FrozenBase);
            break;
          }
        }
      }
      if (!Hit) {
        if (auto *Payload = dyn_cast<GetElementPtrInst>(Group.BaseKey))
          if (!L->isLoopInvariant(Payload))
            Payload->moveBefore(Pre->getTerminator());
        IRBuilder<> B(Pre->getTerminator());
        Value *Base = B.CreateFreeze(Group.BaseKey, "cj.loop.base");
        Value *Addr = B.CreatePtrToInt(Base, B.getInt64Ty());
        Module *M = Pre->getModule();
        Value *Start = loadFirstHeapBound(B, M, "g_cjHeapRangeStart");
        Value *End = loadFirstHeapBound(B, M, "g_cjHeapRangeEnd");
        Hit = B.CreateAnd(B.CreateICmpUGT(Addr, Start),
                          B.CreateICmpULT(Addr, End), "cj.loop.interior");
        for (CallInst *CI : Group.Reads)
          cast<GetElementPtrInst>(getPointerArg(CI))->setOperand(0, Base);
      }
    } else {
      Hit = HoistRelocatedOwnerHit(L, Pre, cast<PHINode>(Group.BaseKey),
                                   Group.InitialOwner);
    }
    SmallPtrSet<Instruction *, 4> ReplacedInteriorHits;
    for (CallInst *CI : Group.Reads) {
      VersionedReads.insert(CI);
      Domains.LeaderOf.erase(CI);
      Domains.LoopDomains.erase(CI);
      if (Value *OldHit = Domains.InteriorHits.lookup(CI)) {
        if (OldHit != Hit)
          if (auto *OldInst = dyn_cast<Instruction>(OldHit))
            ReplacedInteriorHits.insert(OldInst);
        Domains.InteriorHits.erase(CI);
      }
    }
    for (Instruction *DeadHit : ReplacedInteriorHits) {
      bool StillReferenced =
          llvm::any_of(Domains.InteriorHits,
                       [&](const auto &KV) { return KV.second == DeadHit; }) ||
          llvm::any_of(Domains.LoopDomains,
                       [&](const auto &KV) { return KV.second == DeadHit; }) ||
          llvm::any_of(Plans,
                       [&](const VersionPlan &P) { return P.Hit == DeadHit; });
      if (!StillReferenced)
        RecursivelyDeleteTriviallyDeadInstructions(DeadHit);
    }
    Plans.push_back({L, Hit, std::move(Group.Reads)});
  }

  // Strong reads in enclosing loops that index the same relocated RootPhi
  // payload (< 64 bytes offset) can reuse the already-emitted preheader Hit
  // directly (on a miss CJ_MCC_ReadRefField classifies the actual slot).
  if (!RelocatedOwnerHits.empty()) {
    for (CallInst *CI : Barriers) {
      if (!CI->getParent() || CompactBarriers.contains(CI) ||
          HeapSlots.count(CI) || VersionedReads.contains(CI) ||
          CI->getIntrinsicID() != Intrinsic::cj_gcread_ref ||
          CI->getMetadata(BarrierElidedMD))
        continue;
      auto *GEP = dyn_cast<GetElementPtrInst>(getPointerArg(CI));
      if (!GEP || !GEP->isInBounds())
        continue;
      auto *Payload = dyn_cast<GetElementPtrInst>(GEP->getPointerOperand());
      if (!Payload || !Payload->hasAllConstantIndices())
        continue;
      APInt ConstOff(DL.getIndexTypeSizeInBits(Payload->getType()), 0);
      auto *OwnerPhi = dyn_cast<PHINode>(Payload->getPointerOperand());
      if (!OwnerPhi || !Payload->accumulateConstantOffset(DL, ConstOff) ||
          ConstOff.isNegative() || !ConstOff.ult(64))
        continue;
      Value *Hit = RelocatedOwnerHits.lookup(OwnerPhi);
      if (Hit && DT->dominates(cast<Instruction>(Hit), CI)) {
        Domains.LoopDomains[CI] = Hit;
        Domains.LeaderOf.erase(CI);
        Domains.InteriorHits.erase(CI);
        VersionedReads.insert(CI);
      }
    }
  }

  const Triple TT(F.getParent()->getTargetTriple());
  const bool LinuxX86 = TT.isOSLinux() && TT.getArch() == Triple::x86_64;
  Domains.CompareBounds = LinuxX86 && LI && !LI->empty() && Barriers.size() > 1;

  // The reservation table is published once before mutators start. Share
  // its first interval across independent field probes, even when the
  // owners relocate. Only the bounds are invariant: each probe still uses
  // the current slot, including on the secondary-reservation path.
  if (LinuxX86) {
    auto ShareRange = [&](Instruction *At, ArrayRef<CallInst *> Probes,
                          StringRef SizeName) {
      IRBuilder<> B(At);
      Value *Start = loadFirstHeapBound(B, F.getParent(), "g_cjHeapRangeStart");
      Value *End = loadFirstHeapBound(B, F.getParent(), "g_cjHeapRangeEnd");
      FirstReservation Range{Start, B.CreateSub(End, Start, SizeName)};
      for (CallInst *CI : Probes)
        Domains.SharedRanges[CI] = Range;
    };

    // Outside loops, amortize two live bounds over at least three probes.
    // Start at the first read so no loads are speculated on bypass paths.
    if (ReadProbes.size() >= 3)
      ShareRange(ReadProbes.front(), ReadProbes, "cj.read.size");
    for (auto &Group : LoopProbes) {
      SmallVector<CallInst *, 4> ActiveProbes;
      for (CallInst *CI : Group.second.Probes)
        if (!VersionedReads.contains(CI))
          ActiveProbes.push_back(CI);
      // A single indexed header read executes on every trip, even when
      // its payload is rematerialized from a relocated loop phi.
      if (ActiveProbes.empty() ||
          (ActiveProbes.size() < 2 && !Group.second.IndexedHeaderRead))
        continue;
      ShareRange(Group.first->getTerminator(), ActiveProbes, "cj.loop.size");
    }
  }

  // Ensure no LeaderOf follower references a leader that was moved into
  // VersionedReads (which becomes HeapSlots and records no runtime decision).
  if (!VersionedReads.empty()) {
    SmallVector<CallInst *, 8> StaleFollowers;
    for (const auto &KV : Domains.LeaderOf) {
      if (VersionedReads.contains(KV.second))
        StaleFollowers.push_back(KV.first);
    }
    for (CallInst *Follower : StaleFollowers) {
      CallInst *Root = Domains.LeaderOf.lookup(Follower);
      Domains.LeaderOf.erase(Follower);
      if (Value *LD = Domains.LoopDomains.lookup(Root))
        Domains.LoopDomains[Follower] = LD;
    }
  }

  // Make all live-outs explicit while the dominator tree is current. After
  // cloning, the original reads are heap-only and publish no shared domain
  // decision to any follower outside the loop.
  for (auto &Plan : Plans)
    formLCSSA(*Plan.L, *DT, &*LI, nullptr);
  for (auto &Plan : Plans) {
    versionReferenceScan(*Plan.L, Plan.Hit);
    for (CallInst *CI : Plan.Reads)
      HeapSlots.insert(CI);
  }

  // Emitting a range check splits its insertion block. Keep the original
  // terminator as the insertion point, and finish all loop queries first.
  for (auto &Group : Hoist) {
    SmallVector<CallInst *, 2> ActiveHoist;
    for (CallInst *CI : Group.second)
      if (!VersionedReads.contains(CI))
        ActiveHoist.push_back(CI);
    if (ActiveHoist.empty())
      continue;
    IRBuilder<> B(Group.first.first);
    Value *Addr = B.CreatePtrToInt(Group.first.second, B.getInt64Ty());
    Value *Domain =
        emitReservedHeapSlot(B, F.getParent(), Addr, "cj.loop.inheap");
    for (CallInst *CI : ActiveHoist)
      Domains.LoopDomains[CI] = Domain;
  }
  if (!Hoist.empty()) {
    SmallVector<CallInst *, 8> HoistedFollowers;
    for (const auto &KV : Domains.LeaderOf) {
      if (Domains.LoopDomains.count(KV.second))
        HoistedFollowers.push_back(KV.first);
    }
    for (CallInst *Follower : HoistedFollowers) {
      Value *LD = Domains.LoopDomains.lookup(Domains.LeaderOf.lookup(Follower));
      Domains.LeaderOf.erase(Follower);
      Domains.LoopDomains[Follower] = LD;
    }
  }
}

class ReadBarrier {
public:
  ReadBarrier(Function &F, BarrierEpochTracker &Tracker)
      : M(F.getParent()), C(F.getContext()), Tracker(Tracker) {
    const Triple TT(M->getTargetTriple());
    IsX86_64 = TT.getArch() == Triple::x86_64;
  }

  ~ReadBarrier() = default;

  SlotDomainCache *Domains = nullptr;
  Function **StoreBarrierMediumSlowHelper = nullptr;

  bool readFastPath(CallInst *ReadBarrier, Value *RefFieldPtr, bool HeapSlot,
                    std::optional<AtomicOrdering> Order = std::nullopt) {
    setBarrier(ReadBarrier);
    IRBuilder<> Builder(ReadInst);
    // z_x86_64.ad:61-82: an elided heap load still uncolors its loaded value.
    if (ReadInst->getMetadata(BarrierElidedMD)) {
      LoadInst *Load = loadTaggedPointer(Builder, RefFieldPtr, Order);
      Value *Bits = Builder.CreatePtrToInt(Load, Builder.getInt64Ty());
      Value *Uncolored = uncolor(Builder, Bits);
      ReadInst->replaceAllUsesWith(Uncolored);
      ReadInst->eraseFromParent();
      return true;
    }
    BasicBlock *OrigEntryBB = ReadInst->getParent();
    BasicBlock *Domain = nullptr;
    Value *InHeap = nullptr;
    bool ReusedDomain = false;
    if ((ReadBarrier->getIntrinsicID() == Intrinsic::cj_gcread_ref ||
         ReadBarrier->getIntrinsicID() == Intrinsic::cj_gcread_weakref) &&
        !HeapSlot) {
      // Value-type storage can be plain. Route it to the accessor before
      // entering the heap fast path, whose only predicate is the mask test.
      // A dominating access to the same object has already classified it.
      InHeap = Domains ? Domains->lookup(ReadBarrier) : nullptr;
      ReusedDomain = InHeap != nullptr;
      if (!ReusedDomain) {
        Value *PlaceI = Builder.CreatePtrToInt(
            RefFieldPtr, Builder.getInt64Ty(), "cj.read.place.i");
        InHeap = emitReservedHeapSlot(
            Builder, M, PlaceI, "cj.read.inheap",
            Domains && Domains->CompareBounds,
            Domains ? Domains->InteriorHits.lookup(ReadBarrier) : nullptr,
            Domains ? Domains->SharedRanges.lookup(ReadBarrier)
                    : FirstReservation{});
      }
      Domain = ReadInst->getParent();
      Domain->splitBasicBlock(ReadInst, "loadFast");
      Builder.SetInsertPoint(ReadInst);
    }
    BasicBlock *FastTestBB = ReadInst->getParent();
    LoadInst *Load = loadTaggedPointer(Builder, RefFieldPtr, Order);
    Instruction *PtrToInt =
        cast<Instruction>(Builder.CreatePtrToInt(Load, Type::getInt64Ty(C)));
    PtrToInt->setDebugLoc(*Loc);
    Instruction *GCDataLoad = nullptr;
    Instruction *MaskLoad = nullptr;
    const bool Weak = ReadInst->getIntrinsicID() == Intrinsic::cj_gcread_weakref;
    Value *CmpEQ = cmpTaggedPointer(PtrToInt, RefFieldPtr, Builder,
                                    GCDataLoad, MaskLoad);
    LoweredBarrierRecord Rec;
    Rec.BarrierKind = LoweredBarrierRecord::ReadFast;
    Rec.EntryBB = OrigEntryBB;
    Rec.FastTestBB = FastTestBB;
    Rec.GCDataLoad = GCDataLoad;
    Rec.MaskLoad = MaskLoad;
    Rec.PrimaryMaskSlot = Weak ? ES_MarkBad : ES_LoadBad;
    bool Erased = splitFastPathAndSlowPath(FastTestBB, CmpEQ, PtrToInt,
                                           RefFieldPtr, Domain, InHeap, Rec);
    if (InHeap && !ReusedDomain)
      threadReservedHeapSlot(InHeap);
    if (Domain && Domains && Domains->ReceiverReads.contains(ReadBarrier) &&
        !Domains->LoopDomains.count(ReadBarrier) && IsX86_64 &&
        Triple(M->getTargetTriple()).isOSLinux())
      inlinePlainReceiverRead(RefFieldPtr, Rec);
    if (Domain && Domains)
      Domains->record(ReadBarrier, Rec.JoinBB, Rec.SlowBBs.back());
    Tracker.addRecord(std::move(Rec));
    return Erased;
  }

  // CJ_MCC_ReadRefField on Linux x86-64 uses the low owner bit for
  // IsGlobalStruct. After a complete reservation miss, an untagged owner
  // selects RootSlot::LoadPlain (relaxed), even for a local or stack alias.
  // Keep one non-heap predecessor for domain reuse and GC epoch refresh.
  void inlinePlainReceiverRead(Value *Slot, LoweredBarrierRecord &Rec) {
    IRBuilder<> B(ReadInst);
    Value *Owner = B.CreatePtrToInt(getBaseObj(ReadInst), B.getInt64Ty());
    Value *Plain = B.CreateIsNull(B.CreateAnd(Owner, B.getInt64(1)));
    Instruction *Local, *Global;
    SplitBlockAndInsertIfThenElse(Plain, ReadInst, &Local, &Global,
                                  MDBuilder(C).createBranchWeights(2000, 1));
    B.SetInsertPoint(Local);
    auto *Load = B.CreateLoad(DstTy, Slot, "cj.root");
    Load->setAtomic(AtomicOrdering::Monotonic);
    BasicBlock *Join = ReadInst->getParent();
    B.SetInsertPoint(Join, Join->begin());
    auto *Result = B.CreatePHI(DstTy, 2, "cj.nonheap");
    ReadInst->replaceAllUsesWith(Result);
    ReadInst->moveBefore(Global);
    Result->addIncoming(Load, Local->getParent());
    Result->addIncoming(ReadInst, Global->getParent());
    Rec.SlowBBs.back() = Result->getParent();
  }

  // insert a load from RefFieldPtr:
  //   %val = load i8 addrspace1*, i8 addrspace1* addrspace1* %RefFieldPtr
  LoadInst *loadTaggedPointer(IRBuilder<> &Builder, Value *RefFieldPtr,
                              std::optional<AtomicOrdering> Order) {
    LoadInst *Load = Builder.CreateLoad(DstTy, RefFieldPtr);
    Load->setDebugLoc(*Loc);
    Load->setMetadata("cj.colored.value", MDNode::get(C, {}));
    if (Order) {
      Load->setAtomic(*Order);
    }
    return Load;
  }

  // ZGC x86 load_at: weak references test mark-bad, strong test load-bad.
  Value *cmpTaggedPointer(Value *TagPtr, Value *Slot, IRBuilder<> &Builder,
                          Instruction *&GCDataLoad, Instruction *&MaskLoad) {
    Type *I64 = Type::getInt64Ty(C);
    const bool Weak = ReadInst->getIntrinsicID() == Intrinsic::cj_gcread_weakref;
    Value *GCData = loadThreadGCData(Builder, M);
    GCDataLoad = cast<Instruction>(GCData);
    Value *Mask = loadThreadMask(Builder, GCData,
                                 Weak ? ThreadGCDataABI::MarkBadMask
                                      : ThreadGCDataABI::LoadBadMask,
                                 Weak ? "cj.markbadmask" : "cj.loadbadmask");
    MaskLoad = cast<Instruction>(Mask);
    MaskLoad->setDebugLoc(*Loc);
    Value *Bad = Builder.CreateAnd(TagPtr, Mask);
    cast<Instruction>(Bad)->setDebugLoc(*Loc);
    Value *CmpEQ = Builder.CreateICmpEQ(Bad, ConstantInt::get(I64, (uint64_t)0));
    cast<Instruction>(CmpEQ)->setDebugLoc(*Loc);
    return CmpEQ;
  }

  // ZGC x86 load_at: the slow stub receives the value tested by the fast
  // path and its slot address. Plain Cangjie value-type storage instead uses
  // the accessor, before any colored load or mask test.
  bool splitFastPathAndSlowPath(BasicBlock *SplitBB, Value *Condition,
                                Instruction *PtrToInt, Value *RefFieldPtr,
                                BasicBlock *Domain, Value *InHeap,
                                LoweredBarrierRecord &Rec) {
    const bool HeapField =
        ReadInst->getIntrinsicID() == Intrinsic::cj_gcread_ref ||
        ReadInst->getIntrinsicID() == Intrinsic::cj_gcread_weakref;
    BasicBlock *Slow = SplitBB->splitBasicBlock(ReadInst, "gcMarked");
    BasicBlock *Succ =
        Slow->splitBasicBlock(ReadInst->getNextNode(), "loadFinish");
    BasicBlock *Fast =
        BasicBlock::Create(C, "gcNoMarked", SplitBB->getParent(), Succ);
    BranchInst::Create(Succ, Fast);
    IRBuilder<> B(Fast->getTerminator());
    B.SetCurrentDebugLocation(*Loc);
    Value *Uncolored = uncolor(B, PtrToInt);
    Instruction *OldBranch = SplitBB->getTerminator();
    B.SetInsertPoint(OldBranch);
    B.CreateCondBr(Condition, Fast, Slow);
    OldBranch->eraseFromParent();

    Value *SlowValue = ReadInst;
    BasicBlock *Accessor = nullptr;
    if (HeapField) {
      B.SetInsertPoint(ReadInst);
      StringRef Name = ReadInst->getIntrinsicID() == Intrinsic::cj_gcread_weakref
          ? "CJ_MCC_LoadBarrierOnWeakOopFieldPreloaded"
          : "CJ_MCC_LoadBarrierOnOopFieldPreloaded";
      Value *Loaded = PtrToInt->getOperand(0);
      FunctionType *Ty = FunctionType::get(
          DstTy, {Loaded->getType(), RefFieldPtr->getType()}, false);
      CallInst *SlowCall = B.CreateCall(M->getOrInsertFunction(Name, Ty),
                                        {Loaded, RefFieldPtr});
      SlowCall->addFnAttr(Attribute::Cold);
      SlowValue = SlowCall;
      if (Domain) {
        Accessor = BasicBlock::Create(C, "loadAccessor", SplitBB->getParent(), Succ);
        BranchInst::Create(Succ, Accessor);
        ReadInst->moveBefore(Accessor->getTerminator());
        OldBranch = Domain->getTerminator();
        B.SetInsertPoint(OldBranch);
        B.CreateCondBr(InHeap, SplitBB, Accessor,
                       MDBuilder(C).createBranchWeights(2000, 1));
        OldBranch->eraseFromParent();
      }
    } else {
      ReadInst->addFnAttr(Attribute::Cold);
    }
    Rec.ReadFastArmBB = Fast;
    Rec.JoinBB = Succ;
    Rec.SlowBBs.push_back(Slow);
    if (Accessor)
      Rec.SlowBBs.push_back(Accessor);

    B.SetInsertPoint(Succ, Succ->getFirstNonPHIIt());
    PHINode *Phi = B.CreatePHI(DstTy, Accessor ? 3 : 2);
    ReadInst->replaceAllUsesWith(Phi);
    Phi->addIncoming(Uncolored, Fast);
    Phi->addIncoming(SlowValue, Slow);
    if (Accessor)
      Phi->addIncoming(ReadInst, Accessor);
    if (HeapField && !Accessor) {
      ReadInst->eraseFromParent();
      return true;
    }
    return false;
  }

  Value *uncolor(IRBuilder<> &Builder, Value *PtrToInt) {
    // ZPointer::uncolor, zAddress.inline.hpp:609-614. On 64-bit targets with
    // fixed shift enabled, shift by constant 16 and emit the fail-closed ABI
    // seal @g_cjFixedLoadShift16.
    Type *I64 = Type::getInt64Ty(C);
    Value *Shift = nullptr;
    if (useFixedLoadShift(M)) {
      emitFixedLoadShiftSeal(M);
      Shift = ConstantInt::get(I64, ZPointerFixedAddressShift);
    } else {
      Constant *ShiftGV = M->getOrInsertGlobal("g_cjLoadShift", I64);
      Shift = Builder.CreateLoad(I64, ShiftGV, "cj.load.shift");
    }
    Value *Address = Builder.CreateLShr(PtrToInt, Shift, "cj.load.address");
    cast<Instruction>(Address)->setDebugLoc(*Loc);
    Instruction *Uncolored =
        cast<Instruction>(Builder.CreateIntToPtr(Address, DstTy));
    Uncolored->setDebugLoc(*Loc);
    return Uncolored;
  }

  void setBarrier(CallInst *CI) {
    ReadInst = CI;
    DstTy = CI->getType();
    Loc = &CI->getDebugLoc();
  }

private:
  Module *M;
  LLVMContext &C;
  BarrierEpochTracker &Tracker;
  bool IsX86_64;
  CallInst *ReadInst = nullptr;
  Type *DstTy = nullptr;
  const DebugLoc *Loc = nullptr;
};

// ZGC zBarrierSetAssembler_x86.cpp:428-628, non-nmethod store barriers.
class WriteBarrier {
public:
  WriteBarrier(Function &F, BarrierEpochTracker &Tracker)
      : M(F.getParent()), C(F.getContext()), Tracker(Tracker) {}

  SlotDomainCache *Domains = nullptr;
  Function **StoreBarrierMediumSlowHelper = nullptr;

  bool storeFastPath(CallInst *CI, bool HeapSlot) {
    IRBuilder<> B(CI);
    B.SetCurrentDebugLocation(CI->getDebugLoc());
    Value *Place = getPointerArg(CI);
    Value *NewVal = getValueArg(CI);
    Type *I64 = B.getInt64Ty();
    // z_x86_64.ad:84-99: route before constructing checks or registering stubs.
    if (CI->getMetadata(BarrierElidedMD)) {
      Value *Data = loadThreadGCData(B, M);
      Value *Good = storeGood(B, Data);
      Value *Colored = color(B, NewVal, Good);
      Value *WordPtr = B.CreateBitCast(Place,
          PointerType::get(I64, Place->getType()->getPointerAddressSpace()));
      StoreInst *SI = B.CreateStore(Colored, WordPtr);
      SI->setAtomic(AtomicOrdering::Unordered);
      LoweredBarrierRecord Rec;
      Rec.BarrierKind = LoweredBarrierRecord::ElidedWrite;
      Rec.EntryBB = CI->getParent();
      Rec.JoinBB = CI->getParent();
      Rec.FastTestBB = CI->getParent();
      Rec.GCDataLoad = cast<Instruction>(Data);
      Rec.MaskLoad = cast<Instruction>(Good);
      Rec.PrimaryMaskSlot = ES_StoreGood;
      Rec.FirstInst = Rec.GCDataLoad;
      Rec.LastInst = SI;
      Tracker.addRecord(std::move(Rec));
      CI->eraseFromParent();
      return true;
    }
    // Resolve a dominating decision while this block still has a terminator.
    Value *KnownInHeap =
        !HeapSlot && Domains ? Domains->lookup(CI) : nullptr;
    unsigned Strength = storeStrength(CI);
    Function *F = CI->getFunction();
    BasicBlock *Entry = CI->getParent();
    BasicBlock *Done = Entry->splitBasicBlock(CI, "storeDone");
    BasicBlock *Native = HeapSlot ? nullptr :
        BasicBlock::Create(C, "storeAccessor", F, Done);
    BasicBlock *Fast = BasicBlock::Create(C, "storeFast", F, Done);
    const bool OutlinedMedium =
        CJOutlineStoreBarrierMedium && Strength != GCWriteRef::NoKeepAlive;
    BasicBlock *Medium =
        OutlinedMedium ? nullptr : BasicBlock::Create(C, "storeMedium", F, Done);
    BasicBlock *Slow = BasicBlock::Create(C, "storeSlow", F, Done);
    BasicBlock *Store = BasicBlock::Create(C, "storeFinish", F, Done);
    Entry->getTerminator()->eraseFromParent();
    B.SetInsertPoint(Entry);
    // Cangjie value types may name stack/plain storage. Classify the slot
    // before entering the heap barrier, as the runtime accessor does.
    if (HeapSlot) {
      B.CreateBr(Fast);
    } else if (KnownInHeap) {
      B.CreateCondBr(KnownInHeap, Fast, Native,
                     MDBuilder(C).createBranchWeights(2000, 1));
      B.SetInsertPoint(Native);
      B.CreateBr(Done);
      CI->moveBefore(Native->getTerminator());
    } else {
      B.CreateBr(Done);
      B.SetInsertPoint(Entry->getTerminator());
      Value *InHeap = emitReservedHeapSlot(
          B, M, B.CreatePtrToInt(Place, I64), "cj.store.inheap",
          Domains && Domains->CompareBounds, nullptr,
          Domains ? Domains->SharedRanges.lookup(CI) : FirstReservation{});
      Instruction *OldBranch = B.GetInsertBlock()->getTerminator();
      B.CreateCondBr(InHeap, Fast, Native);
      OldBranch->eraseFromParent();
      threadReservedHeapSlot(InHeap);
      B.SetInsertPoint(Native);
      B.CreateBr(Done);
      CI->moveBefore(Native->getTerminator());
    }

    B.SetInsertPoint(Fast);
    Value *Data = loadThreadGCData(B, M);
    Value *WordPtr = B.CreateBitCast(Place,
        PointerType::get(I64, Place->getType()->getPointerAddressSpace()));
    Instruction *StoreBadMask =
        storeBarrierFast(B, Place, OutlinedMedium ? Slow : Medium, Store, Data);

    if (OutlinedMedium) {
      B.SetInsertPoint(Slow);
      Value *PlaceI = B.CreatePtrToInt(Place, I64, "cj.store.place.i");
      CallInst *HelperCall = B.CreateCall(
          getStoreBarrierMediumSlow(M, *F, Place->getType(),
                                    StoreBarrierMediumSlowHelper),
          {PlaceI, Data});
      HelperCall->addFnAttr(Attribute::Cold);
      HelperCall->setDoesNotThrow();
    } else {
      B.SetInsertPoint(Medium);
      storeBarrierMedium(B, Strength, Data, WordPtr, Slow, Store);

      B.SetInsertPoint(Slow);
      StringRef Name = Strength == GCWriteRef::NoKeepAlive
          ? "CJ_MCC_StoreBarrierOnHeapFieldNoKeepAlive"
          : "CJ_MCC_StoreBarrierOnHeapField";
      FunctionType *SlowTy = FunctionType::get(B.getVoidTy(), {Place->getType()}, false);
      B.CreateCall(M->getOrInsertFunction(Name, SlowTy), {Place});
    }
    // Only this edge has called out. Never feed the pre-call carrier into the
    // coloring operation after a potential change of mutator.
    Value *Reloaded = loadThreadGCData(B, M);
    B.CreateBr(Store);

    B.SetInsertPoint(Store);
    PHINode *Current = B.CreatePHI(Data->getType(), pred_size(Store),
                                   "cj.gcdata.current");
    for (BasicBlock *Pred : predecessors(Store))
      Current->addIncoming(Pred == Slow ? Reloaded : Data, Pred);
    Value *StoreGood = storeGood(B, Current);
    Value *Colored = color(B, NewVal, StoreGood);
    B.CreateStore(Colored, WordPtr)->setAtomic(AtomicOrdering::Unordered);
    B.CreateBr(Done);

    LoweredBarrierRecord Rec;
    Rec.BarrierKind = LoweredBarrierRecord::StoreFast;
    Rec.EntryBB = Entry;
    Rec.JoinBB = Done;
    Rec.FastTestBB = Fast;
    Rec.StoreFinishBB = Store;
    Rec.SlowBBs.push_back(Slow);
    if (Native)
      Rec.SlowBBs.push_back(Native);
    Rec.GCDataLoad = cast<Instruction>(Data);
    Rec.MaskLoad = StoreBadMask;
    Rec.PrimaryMaskSlot = ES_StoreBad;
    Rec.StoreGoodLoad = cast<Instruction>(StoreGood);
    Rec.StoreSlowReload = cast<Instruction>(Reloaded);
    Rec.StoreFinishGCPhi = Current;
    if (Native && Domains)
      Domains->record(CI, Done, Native);
    Tracker.addRecord(std::move(Rec));

    if (HeapSlot)
      CI->eraseFromParent();
    return HeapSlot;
  }

private:
  Instruction *storeBarrierFast(IRBuilder<> &B, Value *Place,
                                BasicBlock *Medium, BasicBlock *Store,
                                Value *Data) {
    // ZPointerStoreMetadataMask < 65536 (zAddress.hpp): on little-endian
    // targets, load the low 32 bits of StoreBadMask (at offset +32) and test in
    // i32 to emit movzwl + testl 32(%data), %eax without REX.W / partial-reg.
    Type *MaskTy = getEpochSlotType(M, ES_StoreBad);
    Value *LowPtr = B.CreateBitCast(Place,
        PointerType::get(B.getInt16Ty(), Place->getType()->getPointerAddressSpace()));
    Value *Prev = B.CreateZExt(B.CreateLoad(B.getInt16Ty(), LowPtr), MaskTy,
                               "cj.store.prev.low");
    Value *Mask = loadThreadMaskTyped(B, Data, ThreadGCDataABI::StoreBadMask,
                                      MaskTy, "cj.storebadmask");
    Value *Bad = B.CreateAnd(Prev, Mask, "cj.store.bad");
    B.CreateCondBr(B.CreateICmpEQ(Bad, ConstantInt::get(MaskTy, 0)), Store,
                   Medium);
    return cast<Instruction>(Mask);
  }

  Value *storeGood(IRBuilder<> &B, Value *Data) {
    return loadThreadMask(B, Data, ThreadGCDataABI::StoreGoodMask,
                          "cj.storegoodmask");
  }

  Value *color(IRBuilder<> &B, Value *NewVal, Value *Good) {
    Type *I64 = B.getInt64Ty();
    if (isa<ConstantPointerNull>(NewVal))
      return Good;
    Value *NewBits = B.CreatePtrToInt(NewVal, I64, "cj.store.new.bits");
    Value *Shift = nullptr;
    if (useFixedLoadShift(M)) {
      emitFixedLoadShiftSeal(M);
      Shift = ConstantInt::get(I64, ZPointerFixedAddressShift);
    } else {
      Shift = B.CreateLoad(I64, M->getOrInsertGlobal("g_cjLoadShift", I64),
                           "cj.store.shift");
    }
    Value *Colored = B.CreateOr(B.CreateShl(NewBits, Shift), Good, "cj.store.colored");
    return Colored;
  }

  // Shared cold helper for ZGC store-barrier medium (buffer append) + slow
  // (CJ_MCC_StoreBarrierOnHeapField) paths (ZGC zBarrierSetAssembler_x86.cpp:544-578).
  // Deliberately omits "gc-leaf-function" so BarrierEpochTracker treats calls to
  // this helper as an epoch boundary identical to CJ_MCC_StoreBarrierOnHeapField.
  static Function *getStoreBarrierMediumSlow(Module *M, const Function &Caller,
                                             Type *DefaultPlaceTy,
                                             Function **CachedHelper) {
    constexpr StringRef HelperName = "__cj_store_barrier_medium_slow";
    LLVMContext &C = M->getContext();
    Type *I64 = Type::getInt64Ty(C);
    Type *I8Ptr = PointerType::get(Type::getInt8Ty(C), 0);
    auto *FTy = FunctionType::get(Type::getVoidTy(C), {I64, I8Ptr}, false);
    if (CachedHelper && *CachedHelper && (*CachedHelper)->getParent() == M &&
        (*CachedHelper)->getFunctionType() == FTy)
      return *CachedHelper;
    Function *F = Function::Create(FTy, GlobalValue::InternalLinkage,
                                   HelperName, M);
    if (CachedHelper)
      *CachedHelper = F;
    // Keep the Cangjie managed frame contract (FP + start-PC slot + FuncDesc)
    // so signal-based stack walking classifies this in-image PC safely.
    // Mark "cj_fast_call" to suppress return-poll safepoints (the barrier
    // callsite is lowered post-statepoint so the caller holds live refs without
    // a stackmap) while deliberately omitting "gc-leaf-function" so
    // BarrierEpochTracker still treats calls to this helper as epoch boundaries.
    // Force frame-pointer=all so AArch64/x86_64 always emit FP + start-PC even
    // when the first caller does not carry an explicit frame-pointer attribute.
    F->setGC("cangjie");
    F->setUnnamedAddr(GlobalValue::UnnamedAddr::Global);
    F->addFnAttr(Attribute::NoInline);
    F->addFnAttr(Attribute::Cold);
    F->addFnAttr(Attribute::NoUnwind);
    F->addFnAttr(Attribute::OptimizeForSize);
    F->addFnAttr(Attribute::MinSize);
    F->addFnAttr("cj_fast_call");
    F->addFnAttr("frame-pointer", "all");
    for (StringRef Key : {"target-cpu", "target-features"})
      if (Caller.hasFnAttribute(Key))
        F->addFnAttr(Caller.getFnAttribute(Key));
    const Triple TT(M->getTargetTriple());
    if (Caller.hasFnAttribute(Attribute::UWTable))
      F->addFnAttr(Caller.getFnAttribute(Attribute::UWTable));
    else if (TT.isOSWindows())
      F->setUWTableKind(UWTableKind::Default);

    Argument *Place = F->getArg(0);
    Place->setName("place");
    Argument *Data = F->getArg(1);
    Data->setName("gcdata");

    BasicBlock *Entry = BasicBlock::Create(C, "entry", F);
    BasicBlock *Append = BasicBlock::Create(C, "append", F);
    BasicBlock *Slow = BasicBlock::Create(C, "slow", F);
    IRBuilder<> B(Entry);

    auto CurrentOffset = StoreBarrierBufferABI::getCurrentOffset(*M);
    auto GetOffset = [&](StringRef Symbol, uint64_t Offset) -> Value * {
      if (CurrentOffset)
        return B.getInt64(Offset);
      return B.CreateLoad(I64, M->getOrInsertGlobal(Symbol, I64),
                          Symbol.drop_front(2));
    };
    auto GetField = [&](Value *Base, StringRef Symbol, uint64_t Offset,
                        Type *FieldTy) {
      Value *Address =
          B.CreateGEP(B.getInt8Ty(), Base, GetOffset(Symbol, Offset));
      return B.CreateBitCast(Address, FieldTy->getPointerTo());
    };

    Value *Buffer =
        B.CreateLoad(I8Ptr,
                     threadGCField(B, Data, ThreadGCDataABI::StoreBarrierBuffer,
                                   I8Ptr),
                     "cj.store.buffer");
    Value *CurrentPtr = GetField(Buffer, "g_cjStoreBarrierBufferCurrentOffset",
                                 CurrentOffset.value_or(0), I64);
    Value *Current = B.CreateLoad(I64, CurrentPtr, "cj.store.current");
    B.CreateCondBr(B.CreateICmpEQ(Current, B.getInt64(0)), Slow, Append);

    B.SetInsertPoint(Append);
    Value *Next = B.CreateSub(
        Current,
        GetOffset("g_cjStoreBarrierEntrySize",
                  StoreBarrierBufferABI::EntrySize),
        "cj.store.next");
    B.CreateStore(Next, CurrentPtr);
    Value *Entries = GetField(Buffer, "g_cjStoreBarrierBufferBufferOffset",
                              StoreBarrierBufferABI::Buffer, B.getInt8Ty());
    Value *EntrySlot = B.CreateGEP(B.getInt8Ty(), Entries, Next, "cj.store.entry");
    B.CreateStore(Place,
                  GetField(EntrySlot, "g_cjStoreBarrierEntryPOffset",
                           StoreBarrierBufferABI::EntryP, I64));
    Value *WordPtr = B.CreateIntToPtr(Place, I64->getPointerTo(), "cj.store.slot");
    Value *Prev = B.CreateLoad(I64, WordPtr, "cj.store.buffer.prev");
    B.CreateStore(Prev, GetField(EntrySlot, "g_cjStoreBarrierEntryPrevOffset",
                                 StoreBarrierBufferABI::EntryPrev, I64));
    B.CreateRetVoid();

    B.SetInsertPoint(Slow);
    Type *SlowArgTy = DefaultPlaceTy;
    if (Function *Existing = M->getFunction("CJ_MCC_StoreBarrierOnHeapField"))
      if (Existing->arg_size() == 1 && Existing->getArg(0)->getType()->isPointerTy())
        SlowArgTy = Existing->getArg(0)->getType();
    Value *PlacePtr = B.CreateIntToPtr(Place, SlowArgTy, "cj.store.place");
    FunctionType *SlowTy = FunctionType::get(B.getVoidTy(), {SlowArgTy}, false);
    CallInst *SlowCall = B.CreateCall(
        M->getOrInsertFunction("CJ_MCC_StoreBarrierOnHeapField", SlowTy),
        {PlacePtr});
    SlowCall->setTailCall(true);
    B.CreateRetVoid();
    return F;
  }

  void storeBarrierMedium(IRBuilder<> &B, unsigned Strength, Value *Data,
                           Value *WordPtr, BasicBlock *Slow, BasicBlock *Store) {
    if (Strength == GCWriteRef::NoKeepAlive) {
      B.CreateBr(Slow);
      return;
    }
    storeBarrierBufferAdd(B, Data, WordPtr, Slow, Store);
  }

  void storeBarrierBufferAdd(IRBuilder<> &B, Value *Data, Value *Place,
                             BasicBlock *Slow, BasicBlock *Store) {
    auto CurrentOffset = StoreBarrierBufferABI::getCurrentOffset(*M);
    auto GetOffset = [&](StringRef Symbol, uint64_t Offset) -> Value * {
      if (CurrentOffset)
        return B.getInt64(Offset);
      return B.CreateLoad(B.getInt64Ty(),
                          M->getOrInsertGlobal(Symbol, B.getInt64Ty()),
                          Symbol.drop_front(2));
    };
    auto GetField = [&](Value *Base, StringRef Symbol, uint64_t Offset,
                        Type *FieldTy) {
      Value *Address =
          B.CreateGEP(B.getInt8Ty(), Base, GetOffset(Symbol, Offset));
      return B.CreateBitCast(Address, FieldTy->getPointerTo());
    };
    Value *Buffer =
        B.CreateLoad(PointerType::get(B.getInt8Ty(), 0),
                     threadGCField(B, Data, ThreadGCDataABI::StoreBarrierBuffer,
                                   PointerType::get(B.getInt8Ty(), 0)),
                     "cj.store.buffer");
    Value *CurrentPtr = GetField(Buffer, "g_cjStoreBarrierBufferCurrentOffset",
                                CurrentOffset.value_or(0), B.getInt64Ty());
    Value *Current = B.CreateLoad(B.getInt64Ty(), CurrentPtr, "cj.store.current");
    BasicBlock *Append =
        BasicBlock::Create(C, "storeAppend", Slow->getParent(), Slow);
    B.CreateCondBr(B.CreateICmpEQ(Current, B.getInt64(0)), Slow, Append);
    B.SetInsertPoint(Append);
    Value *Next = B.CreateSub(
        Current, GetOffset("g_cjStoreBarrierEntrySize",
                           StoreBarrierBufferABI::EntrySize),
        "cj.store.next");
    B.CreateStore(Next, CurrentPtr);
    Value *Entries = GetField(Buffer, "g_cjStoreBarrierBufferBufferOffset",
                              StoreBarrierBufferABI::Buffer, B.getInt8Ty());
    Value *Entry = B.CreateGEP(B.getInt8Ty(), Entries, Next, "cj.store.entry");
    B.CreateStore(B.CreatePtrToInt(Place, B.getInt64Ty()),
                  GetField(Entry, "g_cjStoreBarrierEntryPOffset",
                           StoreBarrierBufferABI::EntryP, B.getInt64Ty()));
    Value *Prev = B.CreateLoad(B.getInt64Ty(), Place, "cj.store.buffer.prev");
    B.CreateStore(Prev, GetField(Entry, "g_cjStoreBarrierEntryPrevOffset",
                                 StoreBarrierBufferABI::EntryPrev,
                                 B.getInt64Ty()));
    B.CreateBr(Store);
  }

  Module *M;
  LLVMContext &C;
  BarrierEpochTracker &Tracker;
};

// Reject any natural loop L enclosing an irreducible (multi-entry) inner cycle.
// In a reducible subgraph rooted at L->getHeader(), every DFS back-edge u -> v
// inside L satisfies DT.dominates(v, u).
static bool hasIrreducibleInnerCycle(const Loop *L, const DominatorTree &DT) {
  BasicBlock *Header = L->getHeader();
  SmallPtrSet<BasicBlock *, 32> LoopBlocks(L->block_begin(), L->block_end());
  DenseMap<BasicBlock *, uint8_t> State; // 0=unvisited, 1=on-stack, 2=done
  SmallVector<std::pair<BasicBlock *, succ_iterator>, 16> Stack;
  State[Header] = 1;
  Stack.push_back({Header, succ_begin(Header)});
  while (!Stack.empty()) {
    BasicBlock *U = Stack.back().first;
    succ_iterator &It = Stack.back().second;
    if (It == succ_end(U)) {
      State[U] = 2;
      Stack.pop_back();
      continue;
    }
    BasicBlock *V = *It++;
    if (!LoopBlocks.contains(V))
      continue;
    uint8_t &S = State[V];
    if (S == 0) {
      S = 1;
      Stack.push_back({V, succ_begin(V)});
    } else if (S == 1 && !DT.dominates(V, U)) {
      return true;
    }
  }
  return false;
}

// Level 2: Hoist ThreadGCData* and needed barrier masks to the preheader of
// call-free natural loops, carrying them via header PHIs and forcing reloads on
// every barrier slow-path edge before merging back to all latches.
static void hoistCallFreeLoopsGCEpoch(
    Function &F, BarrierEpochTracker &Tracker,
    SmallPtrSetImpl<BasicBlock *> &HoistedLoopBlocks) {
  Module *M = F.getParent();
  DominatorTree DT(F);
  LoopInfo LI(DT);

  SmallVector<Loop *, 8> Worklist(LI.begin(), LI.end());
  while (!Worklist.empty()) {
    Loop *L = Worklist.pop_back_val();
    BasicBlock *Preheader = L->getLoopPreheader();
    BasicBlock *Header = L->getHeader();
    // Require a strict unconditional-branch preheader so no callbr or other
    // nontrivial terminator can execute between the hoisted initial loads and
    // the loop header PHIs. Also reject loops enclosing irreducible cycles.
    auto *PreBr =
        Preheader ? dyn_cast<BranchInst>(Preheader->getTerminator()) : nullptr;
    if (!Preheader || !Header || !PreBr || PreBr->isConditional() ||
        hasIrreducibleInnerCycle(L, DT)) {
      llvm::append_range(Worklist, L->getSubLoops());
      continue;
    }

    // Check every block in L (including all subloops) for external Epoch
    // Boundaries, EH pads, or invokes. Recorded barrier slow-path blocks are
    // directly forced to reload by slow-block identity.
    bool HasExternalBoundary = false;
    SmallVector<std::pair<BasicBlock *, Instruction *>, 8> LoopSlowBBs;
    SmallVector<Instruction *, 16> LoopTracked[ES_Count];
    unsigned NeededMaskBits = 0;
    bool HasAnyTrackedLoad = false;

    for (BasicBlock *BB : L->blocks()) {
      if (BB->isEHPad() || isa<InvokeInst>(BB->getTerminator())) {
        HasExternalBoundary = true;
        break;
      }
      const bool IsSlowBB = Tracker.AllSlowBBs.contains(BB);
      Instruction *LastSlowCall = nullptr;
      for (Instruction &I : *BB) {
        if (isEpochBoundary(I, Tracker.KnownGCDataLoads)) {
          if (!IsSlowBB) {
            HasExternalBoundary = true;
            break;
          }
          LastSlowCall = &I;
        }
        auto It = Tracker.TrackedLoads.find(&I);
        if (It != Tracker.TrackedLoads.end()) {
          EpochSlot S = It->second;
          LoopTracked[S].push_back(&I);
          HasAnyTrackedLoad = true;
          if (S != ES_GCData)
            NeededMaskBits |= (1u << S);
        }
      }
      if (HasExternalBoundary)
        break;
      if (IsSlowBB) {
        Instruction *InsertBefore =
            LastSlowCall ? LastSlowCall->getNextNode() : BB->getTerminator();
        LoopSlowBBs.push_back({BB, InsertBefore});
      }
      if (PHINode *GCPhi = Tracker.StoreFinishGCPhis.lookup(BB))
        LoopTracked[ES_GCData].push_back(GCPhi);
    }

    if (HasExternalBoundary) {
      llvm::append_range(Worklist, L->getSubLoops());
      continue;
    }
    if (!HasAnyTrackedLoad)
      continue;

    for (BasicBlock *BB : L->blocks())
      HoistedLoopBlocks.insert(BB);

    // 1. Emit initial ThreadGCData* and needed mask loads in Preheader.
    IRBuilder<> PreB(PreBr);
    Value *InitVals[ES_Count] = {};
    InitVals[ES_GCData] = loadThreadGCData(PreB, M);
    InitVals[ES_GCData]->setName("cj.gcdata.loop.init");
    Tracker.KnownGCDataLoads.insert(cast<Instruction>(InitVals[ES_GCData]));

    SmallVector<EpochSlot, 4> ActiveSlots;
    ActiveSlots.push_back(ES_GCData);
    for (unsigned S = ES_LoadBad; S < ES_Count; ++S) {
      if (!(NeededMaskBits & (1u << S)))
        continue;
      EpochSlot Slot = static_cast<EpochSlot>(S);
      ActiveSlots.push_back(Slot);
      InitVals[Slot] = loadThreadMaskTyped(
          PreB, InitVals[ES_GCData], getEpochMaskOffset(Slot),
          getEpochSlotType(M, Slot),
          (getEpochSlotName(Slot) + ".loop.init").str());
    }

    // 2. Hard invariant: after every recorded barrier slow-path block inside
    // the loop, reload fresh ThreadGCData* and every loop-carried mask on that
    // slow edge.
    DenseMap<BasicBlock *, Value *> SlowVals[ES_Count];
    for (auto &Entry : LoopSlowBBs) {
      BasicBlock *SlowBB = Entry.first;
      Instruction *InsertBefore = Entry.second;
      Value *SlowGC = Tracker.SlowBlockGCReload.lookup(SlowBB);
      if (!SlowGC) {
        IRBuilder<> SlowB(InsertBefore);
        SlowGC = loadThreadGCData(SlowB, M);
        SlowGC->setName("cj.gcdata.slow");
        Tracker.KnownGCDataLoads.insert(cast<Instruction>(SlowGC));
      }
      SlowVals[ES_GCData][SlowBB] = SlowGC;
      IRBuilder<> MaskB(cast<Instruction>(SlowGC)->getNextNode());
      for (EpochSlot Slot : ActiveSlots) {
        if (Slot == ES_GCData)
          continue;
        SlowVals[Slot][SlowBB] = loadThreadMaskTyped(
            MaskB, SlowGC, getEpochMaskOffset(Slot),
            getEpochSlotType(M, Slot),
            (getEpochSlotName(Slot) + ".slow").str());
      }
    }

    // 3. Wire SSA values across Header, internal merges, subloops, and all
    // latches of L.
    SmallVector<Instruction *, 32> DeadInsts;
    for (EpochSlot Slot : ActiveSlots) {
      if (LoopSlowBBs.empty()) {
        for (Instruction *OrigI : LoopTracked[Slot]) {
          OrigI->replaceAllUsesWith(InitVals[Slot]);
          DeadInsts.push_back(OrigI);
        }
        continue;
      }

      Type *SlotTy = getEpochSlotType(M, Slot);
      PHINode *HeaderPhi = PHINode::Create(
          SlotTy, pred_size(Header), getEpochSlotName(Slot) + ".loop",
          Header->begin());
      SSAUpdater Updater;
      Updater.Initialize(SlotTy, (getEpochSlotName(Slot) + ".epoch").str());
      Updater.AddAvailableValue(Header, HeaderPhi);
      for (auto &SlowEntry : SlowVals[Slot])
        Updater.AddAvailableValue(SlowEntry.first, SlowEntry.second);

      for (BasicBlock *Pred : predecessors(Header)) {
        if (Pred == Preheader)
          HeaderPhi->addIncoming(InitVals[Slot], Pred);
        else
          HeaderPhi->addIncoming(Updater.GetValueAtEndOfBlock(Pred), Pred);
      }

      for (Instruction *OrigI : LoopTracked[Slot]) {
        BasicBlock *UseBB = OrigI->getParent();
        if (SlowVals[Slot].lookup(UseBB) == OrigI)
          continue;
        Value *Repl = (UseBB == Header)
                          ? static_cast<Value *>(HeaderPhi)
                          : Updater.GetValueAtEndOfBlock(UseBB);
        OrigI->replaceAllUsesWith(Repl);
        DeadInsts.push_back(OrigI);
      }
    }

    // Erase replaced mask/gcdata loads (masks first, then gcdata/PHIs).
    for (Instruction *Dead : llvm::reverse(DeadInsts))
      eraseReplacedInst(Dead);
  }
}

static unsigned recordRequiredSlots(const LoweredBarrierRecord &Rec) {
  switch (Rec.BarrierKind) {
  case LoweredBarrierRecord::ElidedWrite:
    return (1u << ES_StoreGood);
  case LoweredBarrierRecord::ReadFast:
    return (1u << Rec.PrimaryMaskSlot);
  case LoweredBarrierRecord::StoreFast:
    return (1u << ES_GCData) | (1u << ES_StoreBad) | (1u << ES_StoreGood);
  }
  llvm_unreachable("invalid BarrierKind");
}

static bool hasEpochBoundaryBetween(
    const LoweredBarrierRecord &Prev, const LoweredBarrierRecord &Next,
    const SmallPtrSetImpl<const Instruction *> &KnownGCDataLoads) {
  BasicBlock *BB = Next.EntryBB;
  if (!Prev.JoinBB || !BB)
    return true;
  // A bounds or null guard can split consecutive reads. Walk back through
  // single-predecessor blocks so the previous join (including all slow
  // reloads) dominates the next test. Reject merges, calls that may poll,
  // and long live ranges.
  if (BB != Prev.JoinBB) {
    if (Prev.BarrierKind != LoweredBarrierRecord::ReadFast ||
        Next.BarrierKind != LoweredBarrierRecord::ReadFast ||
        Prev.PrimaryMaskSlot != Next.PrimaryMaskSlot)
      return true;
    unsigned Budget = 8;
    while (BB != Prev.JoinBB) {
      if (!Budget-- || BB->isEHPad())
        return true;
      for (Instruction &I : *BB)
        if (isEpochBoundary(I, KnownGCDataLoads))
          return true;
      BB = BB->getSinglePredecessor();
      if (!BB || !isa<BranchInst>(BB->getTerminator()))
        return true;
    }
  }
  BasicBlock::iterator StartIt =
      (Prev.BarrierKind == LoweredBarrierRecord::ElidedWrite)
          ? std::next(Prev.LastInst->getIterator())
          : BB->getFirstNonPHI()->getIterator();
  BasicBlock::iterator EndIt =
      (Next.BarrierKind == LoweredBarrierRecord::ElidedWrite)
          ? Next.FirstInst->getIterator()
          : BB->getTerminator()->getIterator();
  for (auto It = StartIt; It != EndIt; ++It)
    if (isEpochBoundary(*It, KnownGCDataLoads))
      return true;
  return false;
}

// Level 1: Reuse (ThreadGCData*, LoadBad, MarkBad, StoreGood, StoreBad) across
// multiple barriers in a straight-line epoch segment, merging slow-path
// reloads via PHIs at each barrier join block.
static void cacheGCEpoch(
    Function &F, BarrierEpochTracker &Tracker,
    const SmallPtrSetImpl<BasicBlock *> &HoistedLoopBlocks) {
  Module *M = F.getParent();

  const size_t N = Tracker.Records.size();
  size_t I = 0;
  while (I < N) {
    if (HoistedLoopBlocks.contains(Tracker.Records[I].EntryBB)) {
      ++I;
      continue;
    }
    size_t J = I;
    while (J + 1 < N &&
           !HoistedLoopBlocks.contains(Tracker.Records[J + 1].EntryBB) &&
           !hasEpochBoundaryBetween(Tracker.Records[J], Tracker.Records[J + 1],
                                    Tracker.KnownGCDataLoads)) {
      ++J;
    }
    if (J == I) {
      // Single barrier in this epoch segment: already minimal.
      ++I;
      continue;
    }

    const size_t Len = J - I + 1;
    SmallVector<unsigned, 8> FutureSlots(Len, 0);
    for (size_t K = Len - 1; K > 0; --K)
      FutureSlots[K - 1] =
          FutureSlots[K] | recordRequiredSlots(Tracker.Records[I + K]);

    Value *Live[ES_Count] = {};
    for (size_t K = 0; K < Len; ++K) {
      LoweredBarrierRecord &Rec = Tracker.Records[I + K];
      const unsigned Future = FutureSlots[K];

      if (Rec.BarrierKind == LoweredBarrierRecord::ElidedWrite) {
        if (Live[ES_StoreGood]) {
          Rec.MaskLoad->replaceAllUsesWith(Live[ES_StoreGood]);
          eraseReplacedInst(Rec.MaskLoad);
          eraseReplacedInst(Rec.GCDataLoad);
        } else if (Live[ES_GCData]) {
          Rec.GCDataLoad->replaceAllUsesWith(Live[ES_GCData]);
          eraseReplacedInst(Rec.GCDataLoad);
          Live[ES_StoreGood] = Rec.MaskLoad;
        } else {
          Live[ES_GCData] = Rec.GCDataLoad;
          Live[ES_StoreGood] = Rec.MaskLoad;
        }
        continue;
      }

      if (Rec.BarrierKind == LoweredBarrierRecord::ReadFast) {
        EpochSlot MaskSlot = Rec.PrimaryMaskSlot;
        if (Live[MaskSlot]) {
          Rec.MaskLoad->replaceAllUsesWith(Live[MaskSlot]);
          eraseReplacedInst(Rec.MaskLoad);
          eraseReplacedInst(Rec.GCDataLoad);
        } else if (Live[ES_GCData]) {
          Rec.GCDataLoad->replaceAllUsesWith(Live[ES_GCData]);
          eraseReplacedInst(Rec.GCDataLoad);
          Live[MaskSlot] = Rec.MaskLoad;
        } else {
          Live[ES_GCData] = Rec.GCDataLoad;
          Live[MaskSlot] = Rec.MaskLoad;
        }

        // Determine which currently live slots are needed by later barriers.
        unsigned KeepBits = 0;
        bool FutureNeedsUncachedMask = false;
        for (unsigned S = ES_LoadBad; S < ES_Count; ++S) {
          if (!(Future & (1u << S)))
            continue;
          if (Live[S])
            KeepBits |= (1u << S);
          else
            FutureNeedsUncachedMask = true;
        }
        if (Live[ES_GCData] &&
            ((Future & (1u << ES_GCData)) || FutureNeedsUncachedMask))
          KeepBits |= (1u << ES_GCData);

        if (KeepBits == 0) {
          std::fill(std::begin(Live), std::end(Live), nullptr);
          continue;
        }

        // Reload kept slots on every slow edge (gcMarked, loadAccessor) after
        // the slow call, then merge via PHI at JoinBB (loadFinish).
        DenseMap<BasicBlock *, Value *> EdgeVals[ES_Count];
        for (unsigned S = 0; S < ES_Count; ++S)
          if (KeepBits & (1u << S))
            EdgeVals[S][Rec.ReadFastArmBB] = Live[S];

        for (BasicBlock *SlowBB : Rec.SlowBBs) {
          IRBuilder<> SlowB(SlowBB->getTerminator());
          Value *SlowGC = loadThreadGCData(SlowB, M);
          SlowGC->setName("cj.gcdata.slow");
          Tracker.KnownGCDataLoads.insert(cast<Instruction>(SlowGC));
          if (KeepBits & (1u << ES_GCData))
            EdgeVals[ES_GCData][SlowBB] = SlowGC;
          for (unsigned S = ES_LoadBad; S < ES_Count; ++S) {
            if (!(KeepBits & (1u << S)))
              continue;
            EpochSlot Slot = static_cast<EpochSlot>(S);
            EdgeVals[Slot][SlowBB] = loadThreadMaskTyped(
                SlowB, SlowGC, getEpochMaskOffset(Slot),
                getEpochSlotType(M, Slot),
                (getEpochSlotName(Slot) + ".slow").str());
          }
        }

        Value *NextLive[ES_Count] = {};
        for (unsigned S = 0; S < ES_Count; ++S) {
          if (!(KeepBits & (1u << S)))
            continue;
          EpochSlot Slot = static_cast<EpochSlot>(S);
          PHINode *JoinPhi = PHINode::Create(
              getEpochSlotType(M, Slot), pred_size(Rec.JoinBB),
              getEpochSlotName(Slot) + ".epoch", Rec.JoinBB->begin());
          for (BasicBlock *Pred : predecessors(Rec.JoinBB))
            JoinPhi->addIncoming(EdgeVals[Slot].lookup(Pred), Pred);
          NextLive[Slot] = JoinPhi;
        }
        std::copy(std::begin(NextLive), std::end(NextLive), std::begin(Live));
        continue;
      }

      // StoreFast
      if (Live[ES_GCData]) {
        Rec.GCDataLoad->replaceAllUsesWith(Live[ES_GCData]);
        eraseReplacedInst(Rec.GCDataLoad);
      } else {
        Live[ES_GCData] = Rec.GCDataLoad;
      }
      if (Live[ES_StoreBad]) {
        Rec.MaskLoad->replaceAllUsesWith(Live[ES_StoreBad]);
        eraseReplacedInst(Rec.MaskLoad);
      } else {
        Live[ES_StoreBad] = Rec.MaskLoad;
      }

      BasicBlock *StoreSlowBB = Rec.SlowBBs[0];
      BasicBlock *StoreAccessorBB =
          Rec.SlowBBs.size() > 1 ? Rec.SlowBBs[1] : nullptr;

      // Determine masks to carry through StoreFinishBB.
      unsigned FinishMaskBits = 0;
      const bool ReusePreStoreGood = (Live[ES_StoreGood] != nullptr);
      if (ReusePreStoreGood)
        FinishMaskBits |= (1u << ES_StoreGood);
      for (unsigned S = ES_LoadBad; S < ES_Count; ++S) {
        if (S == ES_StoreGood)
          continue;
        if (Live[S] && (Future & (1u << S)))
          FinishMaskBits |= (1u << S);
      }

      // Reload needed masks in StoreSlowBB right after StoreSlowReload.
      Value *SlowMaskVals[ES_Count] = {};
      if (FinishMaskBits) {
        IRBuilder<> SlowB(Rec.StoreSlowReload->getNextNode());
        for (unsigned S = ES_LoadBad; S < ES_Count; ++S) {
          if (!(FinishMaskBits & (1u << S)))
            continue;
          EpochSlot Slot = static_cast<EpochSlot>(S);
          SlowMaskVals[Slot] = loadThreadMaskTyped(
              SlowB, Rec.StoreSlowReload, getEpochMaskOffset(Slot),
              getEpochSlotType(M, Slot),
              (getEpochSlotName(Slot) + ".slow").str());
        }
      }

      Value *FinishVals[ES_Count] = {};
      FinishVals[ES_GCData] = Rec.StoreFinishGCPhi;
      for (unsigned S = ES_LoadBad; S < ES_Count; ++S) {
        if (!(FinishMaskBits & (1u << S)))
          continue;
        EpochSlot Slot = static_cast<EpochSlot>(S);
        PHINode *FinPhi = PHINode::Create(
            getEpochSlotType(M, Slot), pred_size(Rec.StoreFinishBB),
            getEpochSlotName(Slot) + ".epoch", Rec.StoreFinishBB->begin());
        for (BasicBlock *Pred : predecessors(Rec.StoreFinishBB))
          FinPhi->addIncoming(
              Pred == StoreSlowBB ? SlowMaskVals[Slot] : Live[Slot], Pred);
        FinishVals[Slot] = FinPhi;
      }

      if (ReusePreStoreGood) {
        Rec.StoreGoodLoad->replaceAllUsesWith(FinishVals[ES_StoreGood]);
        eraseReplacedInst(Rec.StoreGoodLoad);
      } else {
        FinishVals[ES_StoreGood] = Rec.StoreGoodLoad;
      }

      // Determine what remains live at JoinBB (storeDone) for later barriers.
      unsigned KeepBits = 0;
      bool FutureNeedsUncachedMask = false;
      for (unsigned S = ES_LoadBad; S < ES_Count; ++S) {
        if (!(Future & (1u << S)))
          continue;
        if (FinishVals[S])
          KeepBits |= (1u << S);
        else
          FutureNeedsUncachedMask = true;
      }
      if ((Future & (1u << ES_GCData)) || FutureNeedsUncachedMask)
        KeepBits |= (1u << ES_GCData);

      if (KeepBits == 0) {
        if (Rec.StoreFinishGCPhi && Rec.StoreFinishGCPhi->use_empty())
          Rec.StoreFinishGCPhi->eraseFromParent();
        std::fill(std::begin(Live), std::end(Live), nullptr);
        continue;
      }

      if (!StoreAccessorBB) {
        // storeFinish is the sole predecessor of storeDone.
        for (unsigned S = 0; S < ES_Count; ++S)
          Live[S] = (KeepBits & (1u << S)) ? FinishVals[S] : nullptr;
        if (!(KeepBits & (1u << ES_GCData)) && Rec.StoreFinishGCPhi &&
            Rec.StoreFinishGCPhi->use_empty())
          Rec.StoreFinishGCPhi->eraseFromParent();
      } else {
        // Reload kept slots on storeAccessor after CJ_MCC_WriteRefField, then
        // merge at storeDone.
        Value *AccVals[ES_Count] = {};
        IRBuilder<> AccB(StoreAccessorBB->getTerminator());
        Value *AccGC = loadThreadGCData(AccB, M);
        AccGC->setName("cj.gcdata.slow");
        Tracker.KnownGCDataLoads.insert(cast<Instruction>(AccGC));
        AccVals[ES_GCData] = AccGC;
        for (unsigned S = ES_LoadBad; S < ES_Count; ++S) {
          if (!(KeepBits & (1u << S)))
            continue;
          EpochSlot Slot = static_cast<EpochSlot>(S);
          AccVals[Slot] = loadThreadMaskTyped(
              AccB, AccGC, getEpochMaskOffset(Slot),
              getEpochSlotType(M, Slot),
              (getEpochSlotName(Slot) + ".slow").str());
        }
        Value *NextLive[ES_Count] = {};
        for (unsigned S = 0; S < ES_Count; ++S) {
          if (!(KeepBits & (1u << S)))
            continue;
          EpochSlot Slot = static_cast<EpochSlot>(S);
          PHINode *DonePhi = PHINode::Create(
              getEpochSlotType(M, Slot), pred_size(Rec.JoinBB),
              getEpochSlotName(Slot) + ".epoch", Rec.JoinBB->begin());
          for (BasicBlock *Pred : predecessors(Rec.JoinBB))
            DonePhi->addIncoming(
                Pred == StoreAccessorBB ? AccVals[Slot] : FinishVals[Slot],
                Pred);
          NextLive[Slot] = DonePhi;
        }
        std::copy(std::begin(NextLive), std::end(NextLive), std::begin(Live));
      }
    }
    I = J + 1;
  }
}

static void optimizeGCEpoch(Function &F, BarrierEpochTracker &Tracker) {
  if (Tracker.Records.empty())
    return;
  SmallPtrSet<BasicBlock *, 32> HoistedLoopBlocks;
  hoistCallFreeLoopsGCEpoch(F, Tracker, HoistedLoopBlocks);
  // Keep the fast path contiguous with the read. For non-hoisted barriers
  // attach explicit 2000:1 weights; in loops with hoisted masks, Attribute::Cold
  // on the slow call already gives BPI cold-call layout (fast fallthrough,
  // out-of-line slow path) without triggering RAGreedy extreme-weight spills.
  for (const auto &Rec : Tracker.Records) {
    if (Rec.BarrierKind != LoweredBarrierRecord::ReadFast ||
        HoistedLoopBlocks.contains(Rec.FastTestBB))
      continue;
    Rec.FastTestBB->getTerminator()->setMetadata(
        LLVMContext::MD_prof,
        MDBuilder(F.getContext()).createBranchWeights(2000, 1));
  }
  cacheGCEpoch(F, Tracker, HoistedLoopBlocks);
}

static Instruction *createStoreOrMems(CallBase *CI, IRBuilder<> &Builder) {
  if (!CI || CI->arg_size() < 2) return nullptr;
  Value *ValueArg = CI->getArgOperand(0);
  Value *PtrArg = CI->getArgOperand(1);
  if (ValueArg->getType()->isPointerTy() && PtrArg->getType()->isPointerTy())
    return Builder.CreateStore(ValueArg, PtrArg);
  return nullptr;
}
static void lowerCJMaybeLocalWriteStruct(CallInst &Call,
                                         CJStructTypeGCInfo &GCInfo) {
  Module &M = *Call.getModule();
  IRBuilder<> B(&Call);
  LLVMContext &C = M.getContext();
  Type *RefTy = PointerType::get(Type::getInt8Ty(C), 1);
  Type *SizeTy = M.getDataLayout().getIntPtrType(C);
  Value *Src = B.CreatePointerCast(cangjie::getSource(&Call), RefTy);
  Value *Size = B.CreateZExtOrTrunc(cangjie::getSize(&Call), SizeTy);
  Value *GCTib = GCInfo.getOrInsertStructBarrierGCTib(Call, "CJBarrierLowering");
  FunctionType *FT = FunctionType::get(B.getVoidTy(),
      {RefTy, RefTy, SizeTy, RefTy, SizeTy, GCTib->getType()}, false);
  Function *Callee = M.declareCJRuntimeFunc("CJ_MCC_MaybeLocalWriteStruct", FT, true);
  Callee->addFnAttr("gc-leaf-function");
  SmallVector<OperandBundleDef, 1> Bundles;
  Call.getOperandBundlesAsDefs(Bundles);
  B.CreateCall(Callee, {cangjie::getBaseObj(&Call), cangjie::getDest(&Call),
                        Size, Src, Size, GCTib}, Bundles);
  Call.eraseFromParent();
}

// Only the machine expansion references the poll slot. GlobalDCE can remove
// it before codegen, including when the input already contains the stub.
static bool ensureSafepointSlot(Module &M) {
  Function *Handler = M.getFunction("CJ_MCC_HandleSafepoint");
  constexpr StringRef SlotName = "CJ_MCC_HandleSafepoint.CJStubGV";
  if (!Handler || M.getGlobalVariable(SlotName, true))
    return false;
  const Triple &TT = M.getTargetTriple();
  if (TT.getArch() != Triple::x86_64 && !TT.isAArch64())
    return false;
  bool Needed = llvm::any_of(Handler->users(), [Handler](User *U) {
    if (auto *SP = dyn_cast<GCStatepointInst>(U))
      return SP->getActualCalledFunction() == Handler &&
             SP->getFunction()->hasCangjieGC() &&
             (EnableSafepointOutline ||
              SP->getID() == Cangjie::CJStatepointID::Safepoint);
    auto *CB = dyn_cast<CallBase>(U);
    return CB && CB->getCalledFunction() == Handler &&
           isCangjieSafepointOutlineCall(*CB->getFunction(), *Handler);
  });
  if (!Needed)
    return false;
  auto *Slot = new GlobalVariable(M, Handler->getType(), false,
                                  GlobalValue::InternalLinkage, Handler,
                                  SlotName);
  Slot->addAttribute("cj-native");
  return true;
}

/// CJBarrierLowering - This pass rewrites calls to the llvm.gcread or
/// llvm.gcwrite intrinsics, replacing them with simple loads and stores as
/// directed by the GCStrategy. It also performs automatic root initialization
/// and custom intrinsic lowering.
class CJBarrierLowering : public FunctionPass {
  bool isCJBarrier(Instruction *I);
  Instruction *createReadFastPath(BasicBlock *TrueBranch, Instruction *PtrToInt,
                                  const DebugLoc &Loc);
  PHINode *handleSuccPhi(Instruction *SlowInst, BasicBlock *FalseBranch,
                         Instruction *FastInst, BasicBlock *TrueBranch,
                         BasicBlock *Succ);
  void splitFastPathAndSlowPath(CallBase *ReadInst, BasicBlock *SplitBB,
                                Value *Condition, Instruction *PtrToInt,
                                const DebugLoc &Loc);
  bool lowerFastPathBarriers(Function &F, SetVector<CallInst *> &Barriers,
                             const SmallPtrSetImpl<CallInst *> &HeapSlots,
                             const SmallPtrSetImpl<const CallInst *> &CompactBarriers,
                             SlotDomainCache &Domains,
                             BarrierEpochTracker &Tracker,
                             bool UseTaggedPointer);
  void doLowering(Function &F);
  const Module *CachedHelperModule = nullptr;
  Function *StoreBarrierMediumSlowHelper = nullptr;

public:
  static char ID;
  CodeGenOptLevel OptLevel;

  CJBarrierLowering(CodeGenOptLevel OptLevel = CodeGenOptLevel::Default);
  StringRef getPassName() const override;
  void getAnalysisUsage(AnalysisUsage &AU) const override;
  bool doInitialization(Module &M) override {
    CachedHelperModule = &M;
    StoreBarrierMediumSlowHelper = nullptr;
    return ensureSafepointSlot(M);
  }
  bool doFinalization(Module &M) override {
    if (CachedHelperModule == &M) {
      CachedHelperModule = nullptr;
      StoreBarrierMediumSlowHelper = nullptr;
    }
    return false;
  }

  bool runOnFunction(Function &F) override;
};
} // namespace

// -----------------------------------------------------------------------------

static RegisterPass<CJBarrierLowering> CJBarrierLoweringReg("cj-barrier-lowering", "Cangjie Barrier Lowering", false, false);

char CJBarrierLowering::ID = 0;
char &llvm::CJBarrierLoweringID = CJBarrierLowering::ID;
void llvm::initializeCJBarrierLoweringPass(PassRegistry &) {}

FunctionPass *llvm::createCJBarrierLoweringPass(CodeGenOptLevel OptLevel) {
  return new CJBarrierLowering(OptLevel);
}

CJBarrierLowering::CJBarrierLowering(CodeGenOptLevel OptLevel)
    : FunctionPass(ID), OptLevel(OptLevel) {
}

StringRef CJBarrierLowering::getPassName() const {
  return "Cangjie Lower Garbage Collection Barrier Function";
}

void CJBarrierLowering::getAnalysisUsage(AnalysisUsage &AU) const {
  FunctionPass::getAnalysisUsage(AU);
}

// Lower read and write barrier fast paths in strict program order so each
// lowered barrier's EntryBB/JoinBB chain stays stable for GC-Epoch caching.
bool CJBarrierLowering::lowerFastPathBarriers(
    Function &F, SetVector<CallInst *> &Barriers,
    const SmallPtrSetImpl<CallInst *> &HeapSlots,
    const SmallPtrSetImpl<const CallInst *> &CompactBarriers,
    SlotDomainCache &Domains,
    BarrierEpochTracker &Tracker, bool UseTaggedPointer) {
  bool ReadsGCState = false;
  if (UseTaggedPointer) {
    ReadBarrier RB(F, Tracker);
    WriteBarrier WB(F, Tracker);
    RB.Domains = &Domains;
    WB.Domains = &Domains;
    if (CachedHelperModule != F.getParent()) {
      CachedHelperModule = F.getParent();
      StoreBarrierMediumSlowHelper = nullptr;
    }
    WB.StoreBarrierMediumSlowHelper = &StoreBarrierMediumSlowHelper;
    SmallVector<CallInst *, 8> Elided;
    for (CallInst *CI : Barriers) {
      if (!CI->getParent())
        continue;
      const bool IsElided = CI->getMetadata(BarrierElidedMD) != nullptr;
      if (!IsElided && CompactBarriers.contains(CI))
        continue;
      unsigned ID = CI->getIntrinsicID();
      if (ID == Intrinsic::cj_gcread_ref ||
          ID == Intrinsic::cj_gcread_weakref ||
          ID == Intrinsic::cj_gcread_static_ref) {
        Value *Slot = ID == Intrinsic::cj_gcread_weakref
            ? CI->getArgOperand(GCReadRef::FieldPtr) : getPointerArg(CI);
        ReadsGCState |= !CI->getMetadata(BarrierElidedMD);
        if (RB.readFastPath(CI, Slot, HeapSlots.contains(CI)))
          Elided.push_back(CI);
        continue;
      }
      if (ID == Intrinsic::cj_atomic_load) {
        if (auto Order = decodeC11LoadAtomicOrdering(getAtomicOrder(CI))) {
          ReadsGCState |= !CI->getMetadata(BarrierElidedMD);
          if (RB.readFastPath(CI, CI->getArgOperand(AtomicLoad::Field), false,
                              Order))
            Elided.push_back(CI);
        }
        continue;
      }
      if (ID == Intrinsic::cj_gcwrite_ref) {
        // Without an elision proof, unknown accesses use the runtime accessor.
        if (storeStrength(CI) == GCWriteRef::Unknown &&
            !CI->getMetadata(BarrierElidedMD))
          continue;
        ReadsGCState = true;
        if (WB.storeFastPath(CI, HeapSlots.contains(CI)))
          Elided.push_back(CI);
      }
    }
    for (CallInst *CI : Elided)
      Barriers.remove(CI);
  }

  if (CangjieJIT)
    return false;

  // Discharge only statically proven plain-storage accesses here. Native
  // static roots and unknown heap slots always retain their color protocol.
  for (CallInst *CI : Barriers) {
    const unsigned IID = CI->getIntrinsicID();
    const bool RefOrStruct = IID == Intrinsic::cj_gcwrite_ref ||
                             IID == Intrinsic::cj_gcwrite_struct;
    const bool StaticRefOrStruct = IID == Intrinsic::cj_gcwrite_static_ref ||
                                   IID == Intrinsic::cj_gcwrite_static_struct;
    if (!RefOrStruct && !StaticRefOrStruct)
      continue;
    if (DisableGCSupport || EnableSafepointOnly ||
        (RefOrStruct && isa<ConstantPointerNull>(getBaseObj(CI)) &&
         isPlainStorage(CI))) {
      IRBuilder<> Builder(CI);
      createStoreOrMems(CI, Builder);
      CI->eraseFromParent();
    }
  }
  return ReadsGCState;
}

void CJBarrierLowering::doLowering(Function &F) {
  Module *M = F.getParent();
  CJStructTypeGCInfo GCInfo(*M);
  BarrierMaker GCBarrier(*M, GCInfo);

  for (BasicBlock &BB : F) {
    for (Instruction &I : llvm::make_early_inc_range(BB)) {
      if (isCJBarrier(&I))
        GCBarrier.replaceInstWithBarrier(cast<IntrinsicInst>(&I));
    }
  }
}

bool CJBarrierLowering::isCJBarrier(Instruction *I) {
  IntrinsicInst *CI = dyn_cast<IntrinsicInst>(I);
  if (!CI)
    return false;

  switch (CI->getIntrinsicID()) {
  default:
    return false;
  case Intrinsic::cj_gcwrite_ref:
  case Intrinsic::cj_gcwrite_struct:
  case Intrinsic::cj_gcwrite_static_ref:
  case Intrinsic::cj_gcwrite_static_struct:
  case Intrinsic::cj_gcread_ref:
  case Intrinsic::cj_gcread_weakref:
  case Intrinsic::cj_gcread_struct:
  case Intrinsic::cj_gcread_static_ref:
  case Intrinsic::cj_gcread_static_struct:
  case Intrinsic::cj_copy_struct_field:
  case Intrinsic::cj_atomic_store:
  case Intrinsic::cj_atomic_load:
  case Intrinsic::cj_atomic_swap:
  case Intrinsic::cj_atomic_compare_swap:
  case Intrinsic::cj_array_copy_ref:
  case Intrinsic::cj_array_copy_struct:
  case Intrinsic::cj_array_copy_generic:
  case Intrinsic::cj_assign_generic:
  case Intrinsic::cj_assign_local_generic:
  case Intrinsic::cj_gcwrite_generic:
  case Intrinsic::cj_gcread_generic:
  case Intrinsic::cj_gcwrite_generic_payload:
  case Intrinsic::cj_gcread_generic_payload:
    return true;
  }
}

static bool isSafepointCall(Instruction *I) {
  if (auto *CI = dyn_cast<GCStatepointInst>(I)) {
    Function *Callee = CI->getActualCalledFunction();
    // CI's own type is that of the statepoint intrinsic. The stub forwards no
    // arguments, so only the wrapped callee has to be void().
    if (Callee && Callee->isCangjieSafePoint())
      return Callee->getFunctionType() ==
             FunctionType::get(Type::getVoidTy(I->getContext()), false);
  }
  return false;
}

static Function *getOrInsertSafepointStub(Module *M, Function *Callee) {
  FunctionType *FuncType = Callee->getFunctionType();
  if (Function *F = M->getFunction(SafepointStub))
    return F->getFunctionType() == FuncType ? F : nullptr;
  Function *F = cast<Function>(
      M->getOrInsertFunction(SafepointStub, FuncType).getCallee());
  F->addFnAttr(Attribute::NoInline);
  F->addFnAttr(Attribute::Naked);
  F->setLinkage(GlobalValue::PrivateLinkage);
  // Create function body.
  BasicBlock *BB = BasicBlock::Create(M->getContext(), "", F);
  IRBuilder<> IRB(BB);
  IRB.CreateCall(Callee);
  // Ret does not need to be generated, but the verification fails.
  IRB.CreateRetVoid();
  return F;
}

static bool combineSafepointStub(Module *M,
                                 SetVector<GCStatepointInst *> &Safepoints) {
  if (Safepoints.empty())
    return false;
  Function *F = getOrInsertSafepointStub(
      M, Safepoints.front()->getActualCalledFunction());
  if (!F)
    return false;
  for (auto *SI : Safepoints) {
    // Although the callee is replaced, the call is still a safepoint.
    SI->setArgOperand(GCStatepointInst::CalledFunctionPos, F);
    SI->setArgOperand(GCStatepointInst::IDPos,
                      ConstantInt::get(Type::getInt64Ty(M->getContext()),
                                       Cangjie::CJStatepointID::SafepointStub));
  }
  return true;
}

// llvm.cj.copy.no.ref.struct has already had its concrete AggType and exact
// size checked by CJIRVerifier.  It carries no reference slots and therefore
// bypasses CJBarrierSplit and all runtime barrier entry points.  Restore the
// original byte-copy operation immediately before ordinary CodeGen.
static bool lowerNoReferenceStructCopies(Function &F) {
  SmallVector<IntrinsicInst *, 4> Copies;
  for (BasicBlock &BB : F)
    for (Instruction &I : BB)
      if (auto *II = dyn_cast<IntrinsicInst>(&I))
        if (II->getIntrinsicID() == Intrinsic::cj_copy_no_ref_struct)
          Copies.push_back(II);

  for (IntrinsicInst *II : Copies) {
    IRBuilder<> Builder(II);
    CallInst *Copy = Builder.CreateMemCpy(
        II->getArgOperand(0), II->getParamAlign(0), II->getArgOperand(1),
        II->getParamAlign(1), II->getArgOperand(2), /*isVolatile=*/false);
    Copy->copyMetadata(*II);
    Copy->setMetadata(LLVMContext::MD_cj_agg, nullptr);
    Copy->setDebugLoc(II->getDebugLoc());
    II->eraseFromParent();
  }
  return !Copies.empty();
}

static void classifyAS1SlotRoots(const Value *Slot, bool &AllStaticGlobals,
                                 bool &HasStaticGlobal, bool &HasMutThis) {
  AllStaticGlobals = true;
  HasStaticGlobal = false;
  HasMutThis = false;
  bool SawLeaf = false;
  SmallVector<const Value *, 8> Worklist{Slot};
  SmallPtrSet<const Value *, 16> Visited;
  while (!Worklist.empty()) {
    const Value *V = Worklist.pop_back_val();
    if (!V || !V->getType()->isPointerTy() || !Visited.insert(V).second)
      continue;
    if (auto *PN = dyn_cast<PHINode>(V)) {
      if (PN->getNumIncomingValues() == 0) {
        AllStaticGlobals = false;
        continue;
      }
      for (const Value *Inc : PN->incoming_values())
        Worklist.push_back(Inc);
      continue;
    }
    if (auto *Sel = dyn_cast<SelectInst>(V)) {
      Worklist.push_back(Sel->getTrueValue());
      Worklist.push_back(Sel->getFalseValue());
      continue;
    }
    if (auto *Reloc = dyn_cast<GCRelocateInst>(V)) {
      if (Reloc->getIntrinsicID() == Intrinsic::cj_gc_relocate) {
        Worklist.push_back(Reloc->getDerivedPtr());
        continue;
      }
    }
    if (auto *Op = dyn_cast<Operator>(V)) {
      switch (Op->getOpcode()) {
      case Instruction::GetElementPtr:
      case Instruction::BitCast:
      case Instruction::AddrSpaceCast:
      case Instruction::Freeze:
        Worklist.push_back(Op->getOperand(0));
        continue;
      case Instruction::Select:
        Worklist.push_back(Op->getOperand(1));
        Worklist.push_back(Op->getOperand(2));
        continue;
      default:
        break;
      }
    }
    if (auto *Alias = dyn_cast<GlobalAlias>(V)) {
      if (!Alias->isInterposable()) {
        Worklist.push_back(Alias->getAliasee());
        continue;
      }
    }
    SawLeaf = true;
    if (auto *GV = dyn_cast<GlobalVariable>(V);
        GV && GV->getAddressSpace() == 0) {
      HasStaticGlobal = true;
      continue;
    }
    AllStaticGlobals = false;
    if (auto *Arg = dyn_cast<Argument>(V); Arg && isCJMutThisArg(Arg))
      HasMutThis = true;
  }
  if (!SawLeaf)
    AllStaticGlobals = false;
}

static Value *castPtrForBarrier(Value *V, IRBuilder<> &IRB, Type *TargetTy) {
  if (V->getType() == TargetTy)
    return V;
  auto *SrcPT = cast<PointerType>(V->getType());
  auto *DstPT = cast<PointerType>(TargetTy);
  if (SrcPT->getAddressSpace() == DstPT->getAddressSpace())
    return IRB.CreateBitCast(V, TargetTy);
  return IRB.CreateAddrSpaceCast(V, TargetTy);
}

static Value *buildReconstructedBaseObj(Value *V, Type *Int8AS1Ty,
                                        Constant *NullBase,
                                        Constant *GlobalBaseTag,
                                        DenseMap<Value *, Value *> &Memo,
                                        Function &F) {
  if (!V || !V->getType()->isPointerTy())
    return NullBase;
  if (auto It = Memo.find(V); It != Memo.end())
    return It->second;

  if (auto *Reloc = dyn_cast<GCRelocateInst>(V)) {
    if (Reloc->getIntrinsicID() == Intrinsic::cj_gc_relocate) {
      Value *Res = buildReconstructedBaseObj(Reloc->getDerivedPtr(), Int8AS1Ty,
                                             NullBase, GlobalBaseTag, Memo, F);
      Memo[V] = Res;
      return Res;
    }
  }
  if (auto *Op = dyn_cast<Operator>(V)) {
    switch (Op->getOpcode()) {
    case Instruction::GetElementPtr:
    case Instruction::BitCast:
    case Instruction::AddrSpaceCast:
    case Instruction::Freeze: {
      Value *Res = buildReconstructedBaseObj(Op->getOperand(0), Int8AS1Ty,
                                             NullBase, GlobalBaseTag, Memo, F);
      Memo[V] = Res;
      return Res;
    }
    case Instruction::Select: {
      if (auto *Sel = dyn_cast<SelectInst>(V)) {
        Value *TB = buildReconstructedBaseObj(Sel->getTrueValue(), Int8AS1Ty,
                                              NullBase, GlobalBaseTag, Memo, F);
        Value *FB = buildReconstructedBaseObj(Sel->getFalseValue(), Int8AS1Ty,
                                              NullBase, GlobalBaseTag, Memo, F);
        Value *Res =
            (TB == FB)
                ? TB
                : SelectInst::Create(Sel->getCondition(), TB, FB, "cj.base.sel",
                                     Sel);
        Memo[V] = Res;
        return Res;
      }
      auto *CE = cast<ConstantExpr>(V);
      Value *TB = buildReconstructedBaseObj(CE->getOperand(1), Int8AS1Ty,
                                            NullBase, GlobalBaseTag, Memo, F);
      Value *FB = buildReconstructedBaseObj(CE->getOperand(2), Int8AS1Ty,
                                            NullBase, GlobalBaseTag, Memo, F);
      Value *Res =
          (TB == FB)
              ? TB
              : cast<Value>(TB);
      Memo[V] = Res;
      return Res;
    }
    default:
      break;
    }
  }
  if (auto *Alias = dyn_cast<GlobalAlias>(V)) {
    if (!Alias->isInterposable()) {
      Value *Res = buildReconstructedBaseObj(Alias->getAliasee(), Int8AS1Ty,
                                             NullBase, GlobalBaseTag, Memo, F);
      Memo[V] = Res;
      return Res;
    }
  }
  if (auto *PN = dyn_cast<PHINode>(V)) {
    PHINode *BasePN = PHINode::Create(Int8AS1Ty, PN->getNumIncomingValues(),
                                      "cj.base.phi", PN);
    Memo[V] = BasePN;
    Value *Common = nullptr;
    bool AllSame = true;
    for (unsigned I = 0, E = PN->getNumIncomingValues(); I < E; ++I) {
      Value *IncBase = buildReconstructedBaseObj(
          PN->getIncomingValue(I), Int8AS1Ty, NullBase, GlobalBaseTag, Memo, F);
      BasePN->addIncoming(IncBase, PN->getIncomingBlock(I));
      if (IncBase != BasePN) {
        if (!Common)
          Common = IncBase;
        else if (Common != IncBase)
          AllSame = false;
      }
    }
    if (AllSame && Common) {
      BasePN->replaceAllUsesWith(Common);
      for (auto &Entry : Memo)
        if (Entry.second == BasePN)
          Entry.second = Common;
      BasePN->eraseFromParent();
      return Common;
    }
    return BasePN;
  }
  if (auto *GV = dyn_cast<GlobalVariable>(V);
      GV && GV->getAddressSpace() == 0) {
    Memo[V] = GlobalBaseTag;
    return GlobalBaseTag;
  }
  if (auto *Arg = dyn_cast<Argument>(V); Arg && isCJMutThisArg(Arg)) {
    Value *BP = F.getArg(Arg->getArgNo() + 1);
    IRBuilder<> EntryIRB(&*F.getEntryBlock().getFirstInsertionPt());
    Value *Res = castPtrForBarrier(BP, EntryIRB, Int8AS1Ty);
    Memo[V] = Res;
    return Res;
  }
  Memo[V] = NullBase;
  return NullBase;
}

// Heap reference fields hold encoded words, so every access needs a barrier.
// Vectorizers may merge neighbouring fields into one <N x ptr addrspace(1)>
// access, which has no barrier form. Split plain and masked accesses back into
// scalar ones, which materializeManagedAS1Barriers then lowers. Accesses to
// AS0 or other plain storage hold plain references and stay as they are.
static bool scalarizeManagedAS1VectorAccesses(Function &F) {
  auto IsAS1PtrVector = [](Type *Ty) {
    auto *VT = dyn_cast<VectorType>(Ty);
    return VT && VT->getElementType()->isPointerTy() &&
           VT->getElementType()->getPointerAddressSpace() == 1;
  };
  auto IsManagedSlot = [](Value *Slot) {
    return Slot->getType()->isPointerTy() &&
           Slot->getType()->getPointerAddressSpace() == 1 &&
           !isCJPlainStorage(Slot);
  };

  // Earlier loads may be replaced and erased before we reach their users.
  // Collect only the instructions and read their live operands when rewriting.
  SmallVector<Instruction *, 8> Accesses;
  for (Instruction &I : instructions(F)) {
    if (I.getMetadata("cj.colored.value") || I.getMetadata("cj.plain.slot"))
      continue;
    if (isa<LoadInst, StoreInst>(I)) {
      Value *Slot = getLoadStorePointerOperand(&I);
      Type *Ty = getLoadStoreType(&I);
      if (!IsAS1PtrVector(Ty) || !IsManagedSlot(Slot))
        continue;
      auto *LI = dyn_cast<LoadInst>(&I);
      auto *SI = dyn_cast<StoreInst>(&I);
      if (isa<ScalableVectorType>(Ty) ||
          !(LI ? LI->isSimple() : SI->isSimple()))
        report_fatal_error("cannot add a GC barrier to a volatile, atomic or "
                           "scalable vector access to heap references");
      Accesses.push_back(&I);
      continue;
    }
    auto *II = dyn_cast<IntrinsicInst>(&I);
    if (!II)
      continue;
    switch (II->getIntrinsicID()) {
    case Intrinsic::masked_load:
    case Intrinsic::masked_store: {
      const bool IsLoad = II->getIntrinsicID() == Intrinsic::masked_load;
      Value *Slot = II->getArgOperand(IsLoad ? 0 : 1);
      Value *Vec = II->getArgOperand(IsLoad ? 2 : 0);
      if (!IsAS1PtrVector(Vec->getType()) || !IsManagedSlot(Slot))
        break;
      if (isa<ScalableVectorType>(Vec->getType()))
        report_fatal_error("cannot add a GC barrier to a scalable masked "
                           "vector access to heap references");
      Accesses.push_back(&I);
      break;
    }
    case Intrinsic::masked_gather:
    case Intrinsic::masked_scatter:
    case Intrinsic::masked_expandload:
    case Intrinsic::masked_compressstore:
    case Intrinsic::vp_load:
    case Intrinsic::vp_store:
    case Intrinsic::vp_gather:
    case Intrinsic::vp_scatter:
    case Intrinsic::experimental_vp_strided_load:
    case Intrinsic::experimental_vp_strided_store: {
      // The first operand is the stored value of a store, else the slot.
      const bool IsLoad = !II->getType()->isVoidTy();
      Type *DataTy = IsLoad ? II->getType() : II->getArgOperand(0)->getType();
      Value *Slot = II->getArgOperand(IsLoad ? 0 : 1);
      Type *SlotTy = Slot->getType()->getScalarType();
      if (IsAS1PtrVector(DataTy) && SlotTy->getPointerAddressSpace() == 1 &&
          (Slot->getType()->isVectorTy() || IsManagedSlot(Slot)))
        report_fatal_error("cannot add GC barriers to " +
                           Twine(II->getCalledFunction()->getName()) +
                           " of heap references");
      break;
    }
    default:
      break;
    }
  }

  const DataLayout &DL = F.getDataLayout();
  const unsigned AliasMD[] = {LLVMContext::MD_alias_scope,
                              LLVMContext::MD_noalias};
  for (Instruction *I : Accesses) {
    const bool IsLoad = !I->getType()->isVoidTy();
    Value *Slot;
    Value *Vec; // Stored value or passthrough for inactive lanes.
    Value *Mask = nullptr;
    Align Alignment;
    if (auto *II = dyn_cast<IntrinsicInst>(I)) {
      const unsigned PtrIdx = IsLoad ? 0 : 1;
      Slot = II->getArgOperand(PtrIdx);
      Vec = II->getArgOperand(IsLoad ? 2 : 0);
      Mask = II->getArgOperand(IsLoad ? 1 : 2);
      Alignment = II->getParamAlign(PtrIdx).valueOrOne();
    } else {
      Slot = getLoadStorePointerOperand(I);
      Vec = IsLoad ? PoisonValue::get(I->getType())
                   : cast<StoreInst>(I)->getValueOperand();
      Alignment = getLoadStoreAlignment(I);
    }

    auto *VT = cast<FixedVectorType>(Vec->getType());
    Type *EltTy = VT->getElementType();
    const uint64_t EltBytes = DL.getTypeStoreSize(EltTy).getFixedValue();
    const unsigned NumElts = VT->getNumElements();

    // Take the vectors apart before the first barrier and build the result
    // after the last one. Barriers are calls, and a wide vector that is live
    // across a call needs an over-aligned spill slot, which the stackmap cannot
    // describe.
    IRBuilder<> IRB(I);
    SmallVector<Value *, 8> Elts;
    SmallVector<Value *, 8> Active;
    for (unsigned Idx = 0; Idx != NumElts; ++Idx) {
      Elts.push_back(IRB.CreateExtractElement(Vec, IRB.getInt64(Idx)));
      Active.push_back(Mask ? IRB.CreateExtractElement(Mask, IRB.getInt64(Idx))
                            : IRB.getTrue());
    }

    for (unsigned Idx = 0; Idx != NumElts; ++Idx) {
      if (match(Active[Idx], PatternMatch::m_Zero()))
        continue;
      Instruction *InsertPt = I;
      BasicBlock *Head = nullptr;
      if (!match(Active[Idx], PatternMatch::m_One())) {
        Head = I->getParent();
        InsertPt = SplitBlockAndInsertIfThen(Active[Idx], I->getIterator(),
                                             /*Unreachable=*/false);
      }
      IRB.SetInsertPoint(InsertPt);
      IRB.SetCurrentDebugLocation(I->getDebugLoc());
      const uint64_t Offset = Idx * EltBytes;
      Value *EltSlot =
          Offset ? IRB.CreateConstGEP1_64(IRB.getInt8Ty(), Slot, Offset) : Slot;
      const Align EltAlign = commonAlignment(Alignment, Offset);
      if (!IsLoad) {
        StoreInst *Elt = IRB.CreateAlignedStore(Elts[Idx], EltSlot, EltAlign);
        Elt->copyMetadata(*I, AliasMD);
        if (auto *SI = dyn_cast<StoreInst>(I))
          Elt->setCJStoreStrength(SI->getCJStoreStrength());
        continue;
      }
      LoadInst *Elt = IRB.CreateAlignedLoad(EltTy, EltSlot, EltAlign);
      Elt->copyMetadata(*I, AliasMD);
      if (!Head) {
        Elts[Idx] = Elt;
        continue;
      }
      IRB.SetInsertPoint(I->getParent(), I->getParent()->begin());
      PHINode *Phi = IRB.CreatePHI(EltTy, 2);
      Phi->addIncoming(Elt, InsertPt->getParent());
      Phi->addIncoming(Elts[Idx], Head);
      Elts[Idx] = Phi;
    }

    if (IsLoad) {
      IRB.SetInsertPoint(I);
      Value *Result = PoisonValue::get(VT);
      for (unsigned Idx = 0; Idx != NumElts; ++Idx)
        Result = IRB.CreateInsertElement(Result, Elts[Idx], IRB.getInt64(Idx));
      I->replaceAllUsesWith(Result);
    }
    I->eraseFromParent();
  }
  return !Accesses.empty();
}

// Lower native managed AS1 load/store instructions into barrier entries at the
// start of CJBarrierLowering so they participate uniformly in dominating-barrier
// elision, slot-domain reuse, loop versioning, ZGC fast-path lowering, and
// 32-bit/Wasm/compact fallback lowering.
static bool materializeManagedAS1Barriers(Function &F) {
  Module *M = F.getParent();
  LLVMContext &C = F.getContext();
  const DataLayout &DL = M->getDataLayout();
  const Triple TT(M->getTargetTriple());
  const bool TagAArch64GlobalSlot = TT.isAArch64() && !TT.isAndroid();
  Type *Int8AS1Ty = PointerType::get(Type::getInt8Ty(C), 1);
  Type *SlotAS1Ty = Int8AS1Ty->getPointerTo(1);
  Type *SlotAS0Ty = Int8AS1Ty->getPointerTo(0);
  Type *I64Ty = Type::getInt64Ty(C);
  Constant *NullBase = ConstantPointerNull::get(cast<PointerType>(Int8AS1Ty));
  Constant *GlobalBaseTag = ConstantExpr::getIntToPtr(
      ConstantInt::get(DL.getIntPtrType(C, 1), 1), Int8AS1Ty);
  DenseMap<Value *, Value *> BaseObjMemo;

  auto TagGlobalFieldSlotIfNeeded = [&](Value *FieldSlot, Value *BaseObj,
                                        bool HasStaticGlobal,
                                        IRBuilder<> &IRB) -> Value * {
    if (!HasStaticGlobal || !TagAArch64GlobalSlot)
      return FieldSlot;
    // On non-Android AArch64, runtime IsGlobalStruct checks bit 63 of field.
    Value *BaseInt = IRB.CreatePtrToInt(BaseObj, I64Ty);
    Value *GlobalBit =
        IRB.CreateShl(IRB.CreateAnd(BaseInt, IRB.getInt64(1)), IRB.getInt64(63));
    Value *SlotInt = IRB.CreatePtrToInt(FieldSlot, I64Ty);
    return IRB.CreateIntToPtr(IRB.CreateOr(SlotInt, GlobalBit),
                              FieldSlot->getType());
  };

  bool Changed = false;
  for (BasicBlock &BB : F) {
    for (Instruction &I : llvm::make_early_inc_range(BB)) {
      if (auto *LI = dyn_cast<LoadInst>(&I)) {
        if (!isManagedAS1RefLoad(*LI))
          continue;
        Value *Slot = LI->getPointerOperand();
        IRBuilder<> IRB(LI);
        IRB.SetCurrentDebugLocation(LI->getDebugLoc());
        bool AllStaticGlobals = false, HasStaticGlobal = false,
             HasMutThis = false;
        classifyAS1SlotRoots(Slot, AllStaticGlobals, HasStaticGlobal,
                             HasMutThis);
        CallInst *ReadCI = nullptr;
        if (AllStaticGlobals) {
          Function *Callee =
              Intrinsic::getOrInsertDeclaration(M, Intrinsic::cj_gcread_static_ref);
          Value *StaticSlot = castPtrForBarrier(Slot, IRB, SlotAS0Ty);
          ReadCI = IRB.CreateCall(Callee, {StaticSlot});
        } else {
          Function *Callee =
              Intrinsic::getOrInsertDeclaration(M, Intrinsic::cj_gcread_ref);
          Value *FieldSlot = castPtrForBarrier(Slot, IRB, SlotAS1Ty);
          Value *BaseObj =
              (HasStaticGlobal || HasMutThis)
                  ? buildReconstructedBaseObj(Slot, Int8AS1Ty, NullBase,
                                              GlobalBaseTag, BaseObjMemo, F)
                  : static_cast<Value *>(NullBase);
          FieldSlot = TagGlobalFieldSlotIfNeeded(FieldSlot, BaseObj,
                                                 HasStaticGlobal, IRB);
          ReadCI = IRB.CreateCall(Callee, {BaseObj, FieldSlot});
        }
        ReadCI->copyMetadata(*LI);
        ReadCI->takeName(LI);
        Value *Res = castPtrForBarrier(ReadCI, IRB, LI->getType());
        LI->replaceAllUsesWith(Res);
        LI->eraseFromParent();
        Changed = true;
      } else if (auto *SI = dyn_cast<StoreInst>(&I)) {
        if (!isManagedAS1RefStore(*SI))
          continue;
        Value *Slot = SI->getPointerOperand();
        Value *Val = SI->getValueOperand();
        IRBuilder<> IRB(SI);
        IRB.SetCurrentDebugLocation(SI->getDebugLoc());
        bool AllStaticGlobals = false, HasStaticGlobal = false,
             HasMutThis = false;
        classifyAS1SlotRoots(Slot, AllStaticGlobals, HasStaticGlobal,
                             HasMutThis);
        CallInst *WriteCI = nullptr;
        Value *ValAS1 = castPtrForBarrier(Val, IRB, Int8AS1Ty);
        if (AllStaticGlobals) {
          Function *Callee =
              Intrinsic::getOrInsertDeclaration(M, Intrinsic::cj_gcwrite_static_ref);
          Value *StaticSlot = castPtrForBarrier(Slot, IRB, SlotAS0Ty);
          WriteCI = IRB.CreateCall(Callee, {ValAS1, StaticSlot});
        } else {
          unsigned Strength = SI->getCJStoreStrength();
          if (Strength == GCWriteRef::Unknown)
            Strength = GCWriteRef::Strong;
          Function *Callee =
              Intrinsic::getOrInsertDeclaration(M, Intrinsic::cj_gcwrite_ref);
          Value *FieldSlot = castPtrForBarrier(Slot, IRB, SlotAS1Ty);
          Value *BaseObj =
              (HasStaticGlobal || HasMutThis)
                  ? buildReconstructedBaseObj(Slot, Int8AS1Ty, NullBase,
                                              GlobalBaseTag, BaseObjMemo, F)
                  : static_cast<Value *>(NullBase);
          FieldSlot = TagGlobalFieldSlotIfNeeded(FieldSlot, BaseObj,
                                                 HasStaticGlobal, IRB);
          WriteCI = IRB.CreateCall(
              Callee, {ValAS1, BaseObj, FieldSlot, IRB.getInt32(Strength)});
        }
        WriteCI->copyMetadata(*SI);
        SI->eraseFromParent();
        Changed = true;
      }
    }
  }
  return Changed;
}

bool CJBarrierLowering::runOnFunction(Function &F) {
  bool Changed = lowerNoReferenceStructCopies(F);
  // Quick exit for functions that do not use Cangjie GC.
  if (!F.hasCangjieGC())
    return Changed;

  Changed |= scalarizeManagedAS1VectorAccesses(F);
  Changed |= materializeManagedAS1Barriers(F);

  // The fast paths access both TLS fields and colored reference slots as
  // 64-bit words. A 64-bit ISA can still use an ILP32 data layout (x32).
  const DataLayout &DL = F.getDataLayout();
  const bool UseTaggedPointer = EnableTaggedPointer && !CangjieJIT &&
                                DL.getPointerSize() == 8 &&
                                DL.getPointerSize(1) == 8;

  CJStructTypeGCInfo GCInfo(*F.getParent());
  SetVector<CallInst *> Barriers;
  SetVector<GCStatepointInst *> Safepoints;

  for (BasicBlock &BB : F) {
    for (Instruction &I : llvm::make_early_inc_range(BB)) {
      auto *CI = dyn_cast<IntrinsicInst>(&I);
      if (CI && CI->getIntrinsicID() == Intrinsic::cj_maybe_local_write_struct) {
        lowerCJMaybeLocalWriteStruct(*CI, GCInfo);
        Changed = true;
      } else if (isCJBarrier(&I))
        Barriers.insert(cast<CallInst>(&I));
      else if (EnableSafepointOutline && isSafepointCall(&I))
        Safepoints.insert(cast<GCStatepointInst>(&I));
    }
  }

  // Analyze the final statepoints before allocation expansion changes the CFG.
  if (UseTaggedPointer)
    analyzeDominatingBarriers(F);

  const Triple &TT = F.getParent()->getTargetTriple();
  if (!Safepoints.empty() && (TT.getArch() == Triple::x86_64 || TT.isAArch64()))
    Changed |= combineSafepointStub(F.getParent(), Safepoints);

  // Independent of barrier set: bare CreateMemMove has no CJ barrier intrinsic.
  // Independent of barrier set: value-struct field load/store is a raw
  // LoadInst/StoreInst, not llvm.cj.gcread/gcwrite.

  if (Barriers.empty()) {
    return Changed;
  }

  const bool SkipFastPathForSize = CJSkipFastPathInMinSize && F.hasMinSize();
  auto isFastPathEligible = [](const CallInst *CI) {
    unsigned ID = CI->getIntrinsicID();
    if (ID == Intrinsic::cj_gcread_ref || ID == Intrinsic::cj_gcread_weakref ||
        ID == Intrinsic::cj_gcread_static_ref)
      return true;
    if (ID == Intrinsic::cj_atomic_load)
      return decodeC11LoadAtomicOrdering(getAtomicOrder(CI)).has_value();
    if (ID == Intrinsic::cj_gcwrite_ref)
      return storeStrength(CI) != GCWriteRef::Unknown;
    return false;
  };

  SmallPtrSet<const CallInst *, 16> CompactBarriers;
  SmallVector<CallInst *, 16> RemainingFastPath;
  if (UseTaggedPointer) {
    for (CallInst *CI : Barriers) {
      if (!isFastPathEligible(CI) || CI->getMetadata(BarrierElidedMD))
        continue;
      if (SkipFastPathForSize ||
          (CJSkipFastPathInColdBlocks &&
           (F.hasFnAttribute(Attribute::Cold) ||
            isa<UnreachableInst>(CI->getParent()->getTerminator())))) {
        CompactBarriers.insert(CI);
      } else {
        RemainingFastPath.push_back(CI);
      }
    }
    if (CJNonLoopBarrierThreshold > 0 &&
        RemainingFastPath.size() >= CJNonLoopBarrierThreshold) {
      DominatorTree DT(F);
      LoopInfo LI(DT);
      SmallVector<CallInst *, 16> NonLoopBarriers;
      for (CallInst *CI : RemainingFastPath) {
        if (!LI.getLoopFor(CI->getParent()))
          NonLoopBarriers.push_back(CI);
      }
      if (NonLoopBarriers.size() >= CJNonLoopBarrierThreshold) {
        for (CallInst *CI : NonLoopBarriers)
          CompactBarriers.insert(CI);
      }
    }
  }
  const bool HasActiveFastPath =
      UseTaggedPointer && !SkipFastPathForSize &&
      llvm::any_of(RemainingFastPath, [&](const CallInst *CI) {
        return !CompactBarriers.contains(CI);
      });

  // Store-good paint needs the load peel at every opt level, -O0 included
  // (zAddress.inline.hpp:609).
  // Classify the incoming IR before lowering any producer. In particular a
  // managed reference read becomes an inttoptr when its color is stripped;
  // that implementation detail is not a fabricated pointer in the input.
  // Elided barriers return before consulting HeapSlots or Domains, so skip
  // both analyses (and any domain-reuse loop cloning) when no non-elided fast
  // paths remain active.
  SmallPtrSet<CallInst *, 16> HeapSlots;
  if (HasActiveFastPath) {
    DominatorTree DT(F);
    for (CallInst *CI : Barriers) {
      if (CompactBarriers.contains(CI))
        continue;
      unsigned ID = CI->getIntrinsicID();
      if (ID != Intrinsic::cj_gcread_ref && ID != Intrinsic::cj_gcread_weakref &&
          ID != Intrinsic::cj_gcwrite_ref)
        continue;
      Value *Slot = ID == Intrinsic::cj_gcread_weakref
                        ? CI->getArgOperand(GCReadRef::FieldPtr)
                        : getPointerArg(CI);
      if (isHeapFieldSlot(CI, Slot, &DT))
        HeapSlots.insert(CI);
    }
  }

  SlotDomainCache Domains;
  if (HasActiveFastPath && CJBarrierDomainReuse)
    analyzeSlotDomainLeaders(F, Barriers, CompactBarriers, HeapSlots, Domains);
  BarrierEpochTracker EpochTracker;
  bool ReadsGCState =
      lowerFastPathBarriers(F, Barriers, HeapSlots, CompactBarriers, Domains,
                            EpochTracker, UseTaggedPointer);
  doLowering(F);
  if (ReadsGCState) {
    optimizeGCEpoch(F, EpochTracker);
    modelGCStateAtCalls(F);
  }
  return true;
}
