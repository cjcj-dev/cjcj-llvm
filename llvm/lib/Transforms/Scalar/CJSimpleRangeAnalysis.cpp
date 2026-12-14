//===- CJSimpleRangeAnalysis.cpp --------------------------------*- C++ -*-===//
//
// Copyright (c) Huawei Technologies Co., Ltd. 2025. All rights reserved.
// This source file is part of the Cangjie project, licensed under Apache-2.0
// with Runtime Library Exception.
//
// See https://cangjie-lang.cn/pages/LICENSE for license information.
//
//===----------------------------------------------------------------------===//
//
// This pass implements simple range analysis for integers and floats whose
// values are integers, and optimizes CFG based on the analysis result.
//
//===----------------------------------------------------------------------===//
#include "llvm/Transforms/Scalar/CJSimpleRangeAnalysis.h"

#include "llvm/Analysis/DomTreeUpdater.h"
#include "llvm/IR/InstIterator.h"
#include "llvm/IR/PatternMatch.h"
#include "llvm/InitializePasses.h"
#include "llvm/Support/MathExtras.h"
#include "llvm/Transforms/Scalar.h"
#include "llvm/Transforms/Utils/Local.h"
#include "llvm/Transforms/Utils/SSAUpdater.h"
#include <cstdint>

using namespace llvm;
static cl::opt<bool> EnableCJSimpleRA("enable-cj-simple-ra", cl::Hidden,
                                      cl::init(true));

constexpr unsigned BIT_WIDTH_64 = 64;

// Get integer value of a double ConstantFP if it is an exact int32 integer.
std::pair<bool, int64_t>
CJSimpleRangeAnalysisPass::getValidFPConstantInteger(Value *V) {
  if (auto *CFP = dyn_cast<ConstantFP>(V)) {
    APFloat APF = CFP->getValueAPF();
    if (!APF.isIEEE() || APF.isInfinity() || !APF.isInteger() || APF.isNaN() ||
        !V->getType()->isDoubleTy())
      return {false, 0};
    double Value = APF.convertToDouble();
    // The integers represented by double are also inaccurate up to a certain
    // point. Conservatively, only double in the int32 range is considered.
    if (Value > static_cast<double>(INT32_MAX) ||
        Value < static_cast<double>(INT32_MIN))
      return {false, 0};
    return {true, static_cast<int64_t>(Value)};
  }
  return {false, 0};
}

// Calculate the modular width-W difference of integer V from its base value.
Value *CJSimpleRangeAnalysisPass::getIntRangeFromInitValue(
    Value *V, APInt &Diff, SmallSet<Value *, 8> &Visited) {
  Value *OPLHS;
  ConstantInt *OPConstInt;
  if (!Visited.insert(V).second)
    return V;
  if (auto *Phi = dyn_cast<PHINode>(V)) {
    Value *OriginBV = nullptr;
    APInt OriginDiff = Diff;
    auto *L = LI->getLoopFor(Phi->getParent());
    if (L && L->getHeader() == Phi->getParent())
      return V;
    for (unsigned I = 0, E = Phi->getNumIncomingValues(); I != E; ++I) {
      APInt TmpDiff = Diff;
      auto *BV =
          getIntRangeFromInitValue(Phi->getIncomingValue(I), TmpDiff, Visited);
      if (!OriginBV) {
        OriginBV = BV;
        OriginDiff = TmpDiff;
      } else if (OriginBV != BV || OriginDiff != TmpDiff) {
        return V;
      }
    }
    if (!OriginBV)
      return V;
    Diff = OriginDiff;
    return OriginBV;
  }
  using namespace PatternMatch;
  if (match(V, m_Add(m_Value(OPLHS), m_ConstantInt(OPConstInt)))) {
    Diff += OPConstInt->getValue();
    return getIntRangeFromInitValue(OPLHS, Diff, Visited);
  }
  if (match(V, m_Sub(m_Value(OPLHS), m_ConstantInt(OPConstInt)))) {
    Diff -= OPConstInt->getValue();
    return getIntRangeFromInitValue(OPLHS, Diff, Visited);
  }
  return V;
}

// Calculate the integer-valued difference of double V from its base value.
Value *CJSimpleRangeAnalysisPass::getFPRangeFromInitValue(
    Value *V, int64_t &Diff, SmallSet<Value *, 8> &Visited) {
  Value *OPLHS;
  if (!Visited.insert(V).second)
    return V;
  if (auto *Phi = dyn_cast<PHINode>(V)) {
    Value *OriginBV = nullptr;
    int64_t OriginDiff = Diff;
    auto *L = LI->getLoopFor(Phi->getParent());
    if (L && L->getHeader() == Phi->getParent())
      return V;
    for (unsigned I = 0, E = Phi->getNumIncomingValues(); I != E; ++I) {
      int64_t TmpDiff = Diff;
      auto *BV =
          getFPRangeFromInitValue(Phi->getIncomingValue(I), TmpDiff, Visited);
      if (!OriginBV) {
        OriginBV = BV;
        OriginDiff = TmpDiff;
      } else if (OriginBV != BV || OriginDiff != TmpDiff) {
        return V;
      }
    }
    if (!OriginBV)
      return V;
    Diff = OriginDiff;
    return OriginBV;
  }
  using namespace PatternMatch;
  ConstantFP *OPConstFP;
  if (match(V, m_FAdd(m_Value(OPLHS), m_ConstantFP(OPConstFP)))) {
    std::pair<bool, int64_t> Parsed = getValidFPConstantInteger(OPConstFP);
    int64_t Next;
    if (Parsed.first && !AddOverflow(Diff, Parsed.second, Next) &&
        Next >= INT32_MIN && Next <= INT32_MAX) {
      Diff = Next;
      return getFPRangeFromInitValue(OPLHS, Diff, Visited);
    }
  }
  if (match(V, m_FSub(m_Value(OPLHS), m_ConstantFP(OPConstFP)))) {
    std::pair<bool, int64_t> Parsed = getValidFPConstantInteger(OPConstFP);
    int64_t Next;
    if (Parsed.first && !SubOverflow(Diff, Parsed.second, Next) &&
        Next >= INT32_MIN && Next <= INT32_MAX) {
      Diff = Next;
      return getFPRangeFromInitValue(OPLHS, Diff, Visited);
    }
  }
  return V;
}

CJSimpleRangeAnalysisPass::ConditionState
CJSimpleRangeAnalysisPass::extractConditionState(BranchInst *BI,
                                                 ConditionResult CR,
                                                 BasicBlock *BB) {
  if (auto *ICmp = dyn_cast<ICmpInst>(BI->getCondition())) {
    Value *CmpLHS = ICmp->getOperand(0);
    Value *CmpRHS = ICmp->getOperand(1);
    if (!CmpLHS->getType()->isIntegerTy())
      return ConditionState();
    auto *RHSConst = dyn_cast<ConstantInt>(CmpRHS);
    if (!RHSConst)
      return ConditionState();
    unsigned W = CmpLHS->getType()->getIntegerBitWidth();
    APInt Diff(W, 0);
    SmallSet<Value *, 8> Visited;
    Value *BV = getIntRangeFromInitValue(CmpLHS, Diff, Visited);
    ConditionState CS;
    CS.BV = BV;
    CS.IsFP = false;
    CS.Diff = std::move(Diff);
    CS.CI = RHSConst->getValue();
    CS.Pred = ICmp->getPredicate();
    CS.PredCR = CR;
    CS.BB = BB;
    return CS;
  }
  if (auto *FCmp = dyn_cast<FCmpInst>(BI->getCondition())) {
    Value *CmpLHS = FCmp->getOperand(0);
    Value *CmpRHS = FCmp->getOperand(1);
    CmpInst::Predicate Pred = FCmp->getPredicate();
    if (!CmpLHS->getType()->isDoubleTy() || Pred < CmpInst::FCMP_OEQ ||
        Pred > CmpInst::FCMP_ONE)
      return ConditionState();
    std::pair<bool, int64_t> Parsed = getValidFPConstantInteger(CmpRHS);
    if (!Parsed.first)
      return ConditionState();
    int64_t FPDiff = 0;
    SmallSet<Value *, 8> Visited;
    Value *BV = getFPRangeFromInitValue(CmpLHS, FPDiff, Visited);
    ConditionState CS;
    CS.BV = BV;
    CS.IsFP = true;
    CS.FPDiff = FPDiff;
    CS.FPCI = Parsed.second;
    CS.Pred = Pred;
    CS.PredCR = CR;
    CS.BB = BB;
    return CS;
  }
  return ConditionState();
}

// This function does exactly what its name implies, and in addition
// calculates the difference between the cmp comparator and its base value.
CJSimpleRangeAnalysisPass::ConditionState
CJSimpleRangeAnalysisPass::findMostRecentConditionBr(BasicBlock *BB,
                                                     BasicBlock *Succ) {
  // multi prodecessor, handle this in the future.
  //      1   2
  //       \ / \
  //        3   4
  //        |
  //        5 (curr BB)
  //       / \
  //      6   7
  while (BB->getSingleSuccessor()) {
    // BB is not which we want, just seach above.
    auto *Pred = BB->getSinglePredecessor();
    // Must be single, not unique.
    if (!Pred)
      return ConditionState();
    Succ = BB;
    BB = Pred;
  }
  auto *BI = dyn_cast<BranchInst>(BB->getTerminator());
  if (!BI || !isa<CmpInst>(BI->getCondition()))
    return ConditionState();
  assert(BI->isConditional());
  ConditionResult CR = BI->getSuccessor(0) == Succ ? ConditionResult::TRUE
                                                   : ConditionResult::FALSE;
  return extractConditionState(BI, CR);
}

// Return Prev CR and Curr CR.
std::pair<ConstantRange, ConstantRange>
CJSimpleRangeAnalysisPass::getCRs(const ConditionState &Prev,
                                  const ConditionState &Curr) {
  if (!Prev.BV || !Curr.BV || Prev.IsFP != Curr.IsFP ||
      Prev.BV->getType() != Curr.BV->getType())
    return {ConstantRange::getFull(BIT_WIDTH_64),
            ConstantRange::getFull(BIT_WIDTH_64)};

  auto LookupCachedPrev = [&](ConstantRange &OutCR) -> bool {
    auto BBIt = BBValueCRs.find(Prev.BB);
    if (BBIt == BBValueCRs.end())
      return false;
    auto ValIt = BBIt->second.find(Prev.BV);
    if (ValIt == BBIt->second.end())
      return false;
    OutCR = Prev.PredCR == ConditionResult::FALSE ? ValIt->second.FCR
                                                  : ValIt->second.TCR;
    return true;
  };

  // Integer path: exact modular arithmetic at exact bitwidth W.
  if (!Prev.IsFP) {
    if (!CmpInst::isIntPredicate(Prev.Pred) ||
        !CmpInst::isIntPredicate(Curr.Pred))
      return {ConstantRange::getFull(BIT_WIDTH_64),
              ConstantRange::getFull(BIT_WIDTH_64)};
    unsigned W = Curr.BV->getType()->getIntegerBitWidth();
    assert(Prev.CI.getBitWidth() == W && Prev.Diff.getBitWidth() == W &&
           Curr.CI.getBitWidth() == W && Curr.Diff.getBitWidth() == W);
    auto BuildIntCR = [](const ConditionState &CS) {
      return ConstantRange::makeExactICmpRegion(CS.Pred, CS.CI)
          .sub(ConstantRange(CS.Diff));
    };
    ConstantRange CurrCR = BuildIntCR(Curr);
    ConstantRange PrevCR = ConstantRange::getFull(W);
    if (!LookupCachedPrev(PrevCR)) {
      PrevCR = BuildIntCR(Prev);
      if (Prev.PredCR == ConditionResult::FALSE)
        PrevCR = PrevCR.inverse();
    }
    assert(PrevCR.getBitWidth() == W && CurrCR.getBitWidth() == W);
    return {PrevCR, CurrCR};
  }

  // Double FP path: map ordered FP predicates with integer-valued bounds to
  // 64-bit signed integer ranges.
  DenseMap<unsigned, CmpInst::Predicate> FP2Int = {
      {static_cast<unsigned>(CmpInst::FCMP_OLE), CmpInst::ICMP_SLE},
      {static_cast<unsigned>(CmpInst::FCMP_OLT), CmpInst::ICMP_SLT},
      {static_cast<unsigned>(CmpInst::FCMP_OGE), CmpInst::ICMP_SGE},
      {static_cast<unsigned>(CmpInst::FCMP_OGT), CmpInst::ICMP_SGT},
      {static_cast<unsigned>(CmpInst::FCMP_OEQ), CmpInst::ICMP_EQ},
      {static_cast<unsigned>(CmpInst::FCMP_ONE), CmpInst::ICMP_NE}};
  if (Prev.Pred >= CmpInst::FCMP_OEQ && Prev.Pred <= CmpInst::FCMP_ONE &&
      Curr.Pred >= CmpInst::FCMP_OEQ && Curr.Pred <= CmpInst::FCMP_ONE) {
    int64_t PrevValue = Prev.FPCI - Prev.FPDiff;
    int64_t CurrValue = Curr.FPCI - Curr.FPDiff;
    ConstantRange CurrCR = ConstantRange::makeExactICmpRegion(
        FP2Int[Curr.Pred], APInt(BIT_WIDTH_64, CurrValue));
    ConstantRange PrevCR = ConstantRange::getFull(BIT_WIDTH_64);
    if (!LookupCachedPrev(PrevCR)) {
      PrevCR = ConstantRange::makeExactICmpRegion(
          FP2Int[Prev.Pred], APInt(BIT_WIDTH_64, PrevValue));
      if (Prev.PredCR == ConditionResult::FALSE)
        PrevCR = PrevCR.inverse();
    }
    return {PrevCR, CurrCR};
  }

  return {ConstantRange::getFull(BIT_WIDTH_64),
          ConstantRange::getFull(BIT_WIDTH_64)};
}

void CJSimpleRangeAnalysisPass::rewriteUses(
    BasicBlock *BB, BasicBlock *NewBB,
    DenseMap<Instruction *, Instruction *> &InstMapping) {
  SmallVector<Use *, 8> RewriteInsts;
  for (auto BI = BB->begin(), BE = std::prev(BB->end()); BI != BE; ++BI) {
    for (auto &U : BI->uses()) {
      auto *User = dyn_cast<Instruction>(U.getUser());
      if (User && User->getParent() != BB)
        RewriteInsts.push_back(&U);
    }
    SSAUpdater SSAUpdate;
    SSAUpdate.Initialize(BI->getType(), BI->getName());
    SSAUpdate.AddAvailableValue(BB, &*BI);
    SSAUpdate.AddAvailableValue(NewBB, InstMapping[&*BI]);
    while (!RewriteInsts.empty())
      SSAUpdate.RewriteUse(*RewriteInsts.pop_back_val());
  }
}

// The initial state is Pred->BB->Succ, after this function, the state is
// Pred->New->Succ.
void CJSimpleRangeAnalysisPass::createJumpBB(BasicBlock *Pred, BasicBlock *BB,
                                             BasicBlock *Succ) {
  BasicBlock *NewBB = BasicBlock::Create(
      BB->getContext(), BB->getName() + ".split", BB->getParent(), BB);
  DenseMap<Instruction *, Instruction *> InstMapping;
  auto BI = BB->begin();
  auto BE = std::prev(BB->end());
  // Clone phi node of BB into NewBB.
  for (; PHINode *PN = dyn_cast<PHINode>(BI); ++BI) {
    auto *NewPN =
        PHINode::Create(PN->getType(), 1, PN->getName() + ".split", NewBB);
    NewPN->addIncoming(PN->getIncomingValueForBlock(Pred), Pred);
    InstMapping[PN] = NewPN;
  }
  // Clone other instructions. Some instructions may be redundant, which will be
  // removed in later pass.
  for (; BI != BE; ++BI) { // The last instruction is terminator.
    Instruction *NewI = BI->clone();
    NewBB->getInstList().push_back(NewI);
    InstMapping[&*BI] = NewI;
    // Update operand of NewI.
    for (unsigned I = 0, E = BI->getNumOperands(); I != E; ++I) {
      auto *Inst = dyn_cast<Instruction>(BI->getOperand(I));
      if (Inst == nullptr) {
        continue;
      }
      auto Iter = InstMapping.find(Inst);
      if (Iter != InstMapping.end())
        NewI->setOperand(I, Iter->second);
    }
  }
  // Create terminator instruction of NewBB, and add incoming value of phi in
  // Succ.
  BranchInst::Create(Succ, NewBB);
  for (auto &PN : Succ->phis()) {
    Value *V = PN.getIncomingValueForBlock(BB);
    if (auto *I = dyn_cast<Instruction>(V)) {
      auto Iter = InstMapping.find(I);
      if (Iter != InstMapping.end())
        V = Iter->second;
    }
    PN.addIncoming(V, NewBB);
  }
  // Last, update terminator of Pred, jump to NewBB instead of BB. This must be
  // done at the end, because doing it early will cause the phi information in
  // the BB to be lost.
  auto *TI = Pred->getTerminator();
  for (unsigned I = 0, E = TI->getNumSuccessors(); I != E; ++I) {
    if (TI->getSuccessor(I) == BB) {
      BB->removePredecessor(Pred, true); // Must be true, rewrite need it.
      TI->setSuccessor(I, NewBB);
    }
  }
  // Rewrite uses of instructions in BB outside.
  rewriteUses(BB, NewBB, InstMapping);
  // Do a quick simplify, delete dead instruction.
  SimplifyInstructionsInBlock(NewBB);
}

// return
//  - 0: condition of curr is always false
//  - 1: condition of curr is always true
//  - 2: condition of curr is unknown
CJSimpleRangeAnalysisPass::ConditionResult
CJSimpleRangeAnalysisPass::getConditionResult(const ConditionState &Prev,
                                              const ConditionState &Curr) {
  // Optimization is possible only when the base of the compared value is the
  // same and both conditions have the same type and representation.
  if (!Prev.BV || Prev.BV != Curr.BV || Prev.IsFP != Curr.IsFP ||
      Prev.BV->getType() != Curr.BV->getType())
    return ConditionResult::UNKNOWN;
  std::pair<ConstantRange, ConstantRange> CRs = getCRs(Prev, Curr);
  const ConstantRange &PrevCR = CRs.first;
  const ConstantRange &CurrCR = CRs.second;
  assert(Prev.PredCR != ConditionResult::UNKNOWN);
  if (PrevCR.isFullSet() || PrevCR.isEmptySet() || CurrCR.isFullSet())
    return ConditionResult::UNKNOWN;
  if (CurrCR.contains(PrevCR))
    return ConditionResult::TRUE;
  if (CurrCR.inverse().contains(PrevCR))
    return ConditionResult::FALSE;
  return ConditionResult::UNKNOWN;
}

// For a BB with only one precursor, record the value range info of the BB
// exit. The BB with multiple predecessors and multiple successors is not
// processed because there are too many combinations.
void CJSimpleRangeAnalysisPass::updateBBValueCRs(
    BasicBlock *BB, MapVector<BasicBlock *, ConditionState> &PredInfo,
    ConditionState &CurrCS) {
  auto *Single = BB->getSinglePredecessor();
  if (!Single)
    return;
  for (auto &Entry : PredInfo) {
    BasicBlock *PredBB = Entry.first;
    const ConditionState &CS = Entry.second;
    if (!CS.BV || CurrCS.BV != CS.BV || CS.IsFP != CurrCS.IsFP ||
        CS.BV->getType() != CurrCS.BV->getType() || PredBB != Single)
      continue;
    std::pair<ConstantRange, ConstantRange> CRs = getCRs(CS, CurrCS);
    const ConstantRange &PredCR = CRs.first;
    const ConstantRange &CurrCR = CRs.second;
    if (PredCR.isFullSet() || CurrCR.isFullSet())
      return;
    auto &ValMap = BBValueCRs[BB];
    ValMap.erase(CurrCS.BV);
    ValMap.try_emplace(CurrCS.BV, CurrCR.intersectWith(PredCR),
                       CurrCR.inverse().intersectWith(PredCR));
  }
  return;
}

bool CJSimpleRangeAnalysisPass::processBasicBlock(BasicBlock &BB) {
  auto *BI = dyn_cast<BranchInst>(BB.getTerminator());
  if (!BI || BI->isUnconditional())
    return false;
  // Loop header can not be jumped.
  if (auto *Loop = LI->getLoopFor(&BB))
    if (Loop->getHeader() == &BB)
      return false;
  ConditionState CurrCS =
      extractConditionState(BI, ConditionResult::UNKNOWN, &BB);
  if (!CurrCS.BV)
    return false;
  // Traverse each edge that reaches BB through conditional br and check
  // whether the condition of BB is true for each edge.
  //            bb0 (we find this basic block)
  //           /  \
  //          bb1  bb2 (maybe create an edge from bb2 to bb5)
  //           \  /
  //            bb3 (BB)
  //           /  \
  //         bb4  bb5
  MapVector<BasicBlock *, ConditionState> PredInfo;
  for (auto *PredBB : predecessors(&BB)) {
    auto *L = LI->getLoopFor(PredBB);
    if (L && L->isLoopLatch(PredBB)) // Latch may refresh all values in Loop.
      continue;
    auto TP = findMostRecentConditionBr(PredBB, &BB);
    TP.BB = PredBB;
    PredInfo[PredBB] = TP;
  }
  bool Changed = false;
  for (auto &Entry : PredInfo) {
    BasicBlock *PredBB = Entry.first;
    const ConditionState &CS = Entry.second;
    if (!CS.BV)
      continue;
    ConditionResult CR = getConditionResult(CS, CurrCS);
    if (CR == ConditionResult::UNKNOWN)
      continue;
    createJumpBB(PredBB, &BB, BI->getSuccessor(static_cast<unsigned>(CR) == 0));
    Changed = true;
  }
  updateBBValueCRs(&BB, PredInfo, CurrCS);
  return Changed;
}

// %0 = fadd double %n, -2.000000e+00
// %1 = fadd double %0, -2.000000e+00
// => %1 = fadd double %n, -4.000000e+00
bool CJSimpleRangeAnalysisPass::simplifyBinaryInst(Function &F) {
  bool Changed = false;
  SmallMapVector<Instruction *, std::pair<Value *, APInt>, 8> DeadIntInsts;
  SmallMapVector<Instruction *, std::pair<Value *, int64_t>, 8> DeadFPInsts;
  for (auto &I : instructions(F)) {
    auto *BO = dyn_cast<BinaryOperator>(&I);
    if (!BO)
      continue;
    unsigned Opcode = BO->getOpcode();
    if ((Opcode == Instruction::Add || Opcode == Instruction::Sub) &&
        BO->getType()->isIntegerTy()) {
      unsigned W = BO->getType()->getIntegerBitWidth();
      APInt Diff(W, 0);
      SmallSet<Value *, 8> Visited;
      Value *V = getIntRangeFromInitValue(&I, Diff, Visited);
      if (V && V != &I && V != BO->getOperand(0))
        DeadIntInsts[&I] = {V, std::move(Diff)};
    } else if ((Opcode == Instruction::FAdd || Opcode == Instruction::FSub) &&
               BO->getType()->isDoubleTy()) {
      int64_t Diff = 0;
      SmallSet<Value *, 8> Visited;
      Value *V = getFPRangeFromInitValue(&I, Diff, Visited);
      if (V && V != &I && V != BO->getOperand(0))
        DeadFPInsts[&I] = {V, Diff};
    }
  }
  DenseMap<Value *, Value *> Replaced;
  auto ResolveBase = [&](Value *Base) {
    while (Value *Next = Replaced.lookup(Base))
      Base = Next;
    return Base;
  };
  SmallVector<Instruction *, 8> ToErase;
  for (auto &Entry : DeadIntInsts) {
    Instruction *I = Entry.first;
    auto &Info = Entry.second;
    Value *Base = ResolveBase(Info.first);
    // Do not copy nsw/nuw onto synthesized folded add: folding chains or
    // converting sub -> add can introduce overflow where intermediate steps
    // did not wrap.
    auto *CV = ConstantInt::get(Base->getType(), Info.second);
    auto *New = BinaryOperator::Create(Instruction::Add, Base, CV, "", I);
    I->replaceAllUsesWith(New);
    Replaced[I] = New;
    ToErase.push_back(I);
    Changed = true;
  }
  for (auto &Entry : DeadFPInsts) {
    Instruction *I = Entry.first;
    auto &Info = Entry.second;
    Value *Base = ResolveBase(Info.first);
    auto *CV =
        ConstantFP::get(Base->getType(), static_cast<double>(Info.second));
    auto *New = BinaryOperator::Create(Instruction::FAdd, Base, CV, "", I);
    I->replaceAllUsesWith(New);
    Replaced[I] = New;
    ToErase.push_back(I);
    Changed = true;
  }
  for (Instruction *I : ToErase)
    I->eraseFromParent();
  return Changed;
}

// Dead blocks may cause pass to enter an infinite loop in
// getRangeFromInitValue, must be removed before analysis. For example, a dead
// loop contains the instruction %n = add i64%n, 1.
static bool removeDeadBlocks(Function &F, DominatorTree *DT) {
  DomTreeUpdater DTU(DT, DomTreeUpdater::UpdateStrategy::Lazy);
  return removeUnreachableBlocks(F, DT ? &DTU : nullptr);
}

bool CJSimpleRangeAnalysisPass::runImpl(Function &F, LoopInfo &LI,
                                        DominatorTree &DT) {
  if (!EnableCJSimpleRA)
    return false;
  this->LI = &LI;
  bool Changed;
  bool EverChanged = false;
  EverChanged |= removeDeadBlocks(F, &DT);
  EverChanged |= simplifyBinaryInst(F);
  do {
    Changed = false;
    for (auto &BB : F) // Simplify RangeAnalysis
      Changed |= processBasicBlock(BB);
    EverChanged |= Changed;
  } while (Changed);
  BBValueCRs.clear(); // Must clear it.
  return EverChanged;
}

PreservedAnalyses CJSimpleRangeAnalysisPass::run(Function &F,
                                                 FunctionAnalysisManager &AM) {
  auto &LI = AM.getResult<LoopAnalysis>(F);
  auto &DT = AM.getResult<DominatorTreeAnalysis>(F);
  bool Changed = runImpl(F, LI, DT);
  if (Changed)
    return PreservedAnalyses::none();
  return PreservedAnalyses::all();
}

namespace {
class CJSimpleRangeAnalysis : public FunctionPass {
  CJSimpleRangeAnalysisPass Impl;

public:
  static char ID;
  explicit CJSimpleRangeAnalysis() : FunctionPass(ID) {
    initializeCJSimpleRangeAnalysisPass(*PassRegistry::getPassRegistry());
  }
  ~CJSimpleRangeAnalysis() = default;

  bool runOnFunction(Function &F) override {
    auto &LI = getAnalysis<LoopInfoWrapperPass>().getLoopInfo();
    auto &DT = getAnalysis<DominatorTreeWrapperPass>().getDomTree();
    return Impl.runImpl(F, LI, DT);
  }

  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AU.addRequired<LoopInfoWrapperPass>();
    AU.addRequired<DominatorTreeWrapperPass>();
  }
};
} // namespace

char CJSimpleRangeAnalysis::ID = 0;

FunctionPass *llvm::createCJSimpleRangeAnalysis() {
  return new CJSimpleRangeAnalysis();
}

INITIALIZE_PASS(CJSimpleRangeAnalysis, "cj-simple-range-analysis",
                "Cangjie simple range analysis.", false, false)
