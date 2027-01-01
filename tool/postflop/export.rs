//! Compact JSON export of every postflop decision in one solved spot.
//!
//! Standalone use: `trainer_export <spot.gto>` prints one compact JSON object
//! to stdout. Library use: `export(&solver)` returns the same value, so a
//! driver can solve in memory and export without writing a checkpoint.
//!
//! The walk is a path DFS from the root that recurses ONLY through action
//! children and stops at terminals and chance nodes, so it emits the flop
//! decisions of a flop-rooted spot (board = 3 cards). A node whose either
//! range fails to reach (zero reach mass) is skipped together with its
//! descendants; hands whose relative reach mass rounds to 0 ppm are dropped.
//!
//! Units assumed for the spot config: `starting_pot` (and every chip amount)
//! in centi-BB (1 BB = 100 centi-BB), no rake, one raise per street. The tree
//! therefore already carries centi-BB, and pot / action street totals /
//! per-action EV loss are emitted as rounded centi-BB integers with no extra
//! scaling. Frequencies are basis points (0..10_000), per-hand frequencies are
//! quantized to 0..255, and reach masses are ppm (0..1_000_000).
//!
//! Per node:
//!   path    action indices from the root (index into that node's actions)
//!   player  the actor, 0 = OOP, 1 = IP
//!   pot     chip pot at the node, centi-BB integer
//!   actions per action: [kind, street-total centi-BB integer]; kind is one of
//!           check/bet/fold/call/raise (amount is 0 for check/fold)
//!   freq    reach-weighted aggregate action frequency, basis points, rounded
//!   equity  [oop, ip] range equity vs the opponent reach, basis points,
//!           reach*valid weighted average of per-hand equity
//!   strong  [oop, ip] reach*valid weighted share of hands with equity >= 80%
//!           against the opponent (a top-equity proxy, NOT the nuts), bps
//!   hands   per actor hand: [combo, relativeReachMassPpm,
//!           then per-action freq 0..255, then per-action EV loss centi-BB]
//!           EV loss = best action EV for that hand minus this action's EV
//!   reach   probability both players reach this node, ppm
//!
//! All shares use joint reach, including blocker effects. Missing EVs are
//! never treated as optimal actions. Callers that need non-canonical
//! (isomorphic) branches materialized must run `Solver::ensure_symmetric` on
//! the solver before calling `export`; a flop-only DFS does not cross chance
//! nodes, so it never needs them.

use serde_json::{json, Value};
use solver::tree::KIND_ACTION;
use solver::{NodeView, PathStep, Solver};

/// Reach mass at or below which a range counts as absent at a node.
const NO_REACH_EPS: f64 = 1e-12;
/// Per-hand equity share that counts toward the "strong" proxy.
const STRONG_EQ: f64 = 0.80;

fn round_i(x: f64) -> Result<i64, String> {
    if !x.is_finite() {
        return Err(format!("nonfinite value {x}"));
    }
    Ok(x.round() as i64)
}

/// Export every decision the action-only DFS reaches, as the compact trainer
/// object `{iterations, nodes:[...]}`. Read-only over `solver`.
pub fn export(solver: &Solver) -> Result<Value, String> {
    let mut nodes = Vec::new();
    let mut path = Vec::new();
    dfs(solver, 0, &mut path, &mut nodes, None)?;
    Ok(json!({
        "iterations": solver.iteration,
        "nodes": nodes,
    }))
}

fn dfs(
    solver: &Solver,
    node_idx: u32,
    path: &mut Vec<usize>,
    out: &mut Vec<Value>,
    root_mass: Option<f64>,
) -> Result<(), String> {
    let node = &solver.spot.tree.nodes[node_idx as usize];
    if node.kind != KIND_ACTION {
        // Terminal or chance node: stop, do not descend.
        return Ok(());
    }
    let steps: Vec<PathStep> = path
        .iter()
        .map(|&i| PathStep::Action { index: i })
        .collect();
    let view = solver.node_view(&steps)?;
    let actor = view
        .player
        .ok_or_else(|| format!("action node {node_idx} has no actor"))? as usize;
    let node_mass: f64 = view.players[actor]
        .hands
        .iter()
        .map(|h| h.reach as f64 * h.valid as f64)
        .sum();
    let root_mass = root_mass.unwrap_or(node_mass);
    if node_mass <= NO_REACH_EPS || node_mass / root_mass < 0.0000005 {
        return Ok(());
    }
    out.push(build_node(&view, actor, path, node_mass, root_mass)?);
    let cs = node.children_start as usize;
    for a in 0..node.num_children as usize {
        let child = solver.spot.tree.children[cs + a];
        path.push(a);
        dfs(solver, child, path, out, Some(root_mass))?;
        path.pop();
    }
    Ok(())
}

fn build_node(
    view: &NodeView,
    actor: usize,
    path: &[usize],
    node_mass: f64,
    root_mass: f64,
) -> Result<Value, String> {
    let pot = round_i(view.pot)?;

    let mut actions = Vec::with_capacity(view.actions.len());
    for av in &view.actions {
        actions.push(json!([av.kind, round_i(av.amount)?]));
    }
    let na = view.actions.len();

    // Reach-weighted aggregate action frequency, basis points.
    let mut agg = vec![0f64; na];
    for h in &view.players[actor].hands {
        let r = h.reach as f64 * h.valid as f64;
        if r <= 0.0 {
            continue;
        }
        let strat = h
            .strategy
            .as_ref()
            .ok_or_else(|| format!("actor hand {} missing strategy", h.combo))?;
        if strat.len() != na {
            return Err(format!("strategy length {} != {na} actions", strat.len()));
        }
        for a in 0..na {
            agg[a] += r * strat[a] as f64;
        }
    }
    let mut freq = Vec::with_capacity(na);
    for a in 0..na {
        let f = if node_mass > 0.0 {
            agg[a] / node_mass
        } else {
            0.0
        };
        freq.push(round_i(f * 10_000.0)?);
    }

    // Range equity and the >=80% "strong" share, reach*valid weighted, bps.
    let mut equity = [0i64; 2];
    let mut strong = [0i64; 2];
    for p in 0..2 {
        let (mut num_eq, mut num_strong, mut den) = (0f64, 0f64, 0f64);
        for h in &view.players[p].hands {
            let w = h.reach as f64 * h.valid as f64;
            if w <= 0.0 {
                continue;
            }
            if let Some(eq) = h.eq {
                let eq = eq as f64;
                if !eq.is_finite() {
                    return Err(format!("nonfinite equity for {} ({p})", h.combo));
                }
                num_eq += w * eq;
                if eq >= STRONG_EQ {
                    num_strong += w;
                }
                den += w;
            }
        }
        if den > 0.0 {
            equity[p] = round_i(num_eq / den * 10_000.0)?;
            strong[p] = round_i(num_strong / den * 10_000.0)?;
        }
    }

    // Per actor hand: combo, relative reach mass (ppm), per-action freq
    // (0..255), per-action EV loss (centi-BB). Drop hands rounding to 0 ppm.
    let mut hands = Vec::new();
    for h in &view.players[actor].hands {
        let rel_ppm = round_i(h.reach as f64 * h.valid as f64 / node_mass * 1e6)?;
        if rel_ppm <= 0 {
            continue;
        }
        let strat = h
            .strategy
            .as_ref()
            .ok_or_else(|| format!("actor hand {} missing strategy", h.combo))?;
        let mut row: Vec<Value> = vec![json!(h.combo), json!(rel_ppm)];
        for a in 0..na {
            row.push(json!(round_i(strat[a] as f64 * 255.0)?));
        }
        let evs = h.evs.as_ref().ok_or("missing action EVs")?;
        if evs.len() != na || evs.iter().any(|e| !e.is_some_and(f32::is_finite)) {
            return Err(format!("invalid action EV for {}", h.combo));
        }
        let best = evs
            .iter()
            .flatten()
            .copied()
            .fold(f32::NEG_INFINITY, f32::max);
        for ev in evs.iter().flatten() {
            row.push(json!(round_i((best - ev) as f64)?));
        }
        hands.push(Value::Array(row));
    }

    let reach = round_i(node_mass / root_mass * 1e6)?;

    Ok(json!({
        "path": path,
        "player": actor,
        "pot": pot,
        "actions": actions,
        "freq": freq,
        "equity": equity,
        "strong": strong,
        "hands": hands,
        "reach": reach,
    }))
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let result = run(&args);
    match result {
        Ok(()) => {}
        Err(e) => {
            eprintln!("trainer_export: {e}");
            std::process::exit(1);
        }
    }
}

fn run(args: &[String]) -> Result<(), String> {
    if args.len() != 1 {
        return Err("usage: trainer_export <spot.gto>".into());
    }
    let mut solver = Solver::load(&args[0])?;
    // Materialize isomorphic sibling branches so any query sees full data.
    // Idempotent; a flop-only DFS never crosses a chance node, but keeping it
    // here makes a checkpoint load self-contained for any caller.
    solver.ensure_symmetric();
    let value = export(&solver)?;
    println!(
        "{}",
        serde_json::to_string(&value).map_err(|e| e.to_string())?
    );
    Ok(())
}
