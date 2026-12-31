//! Desktop-only GTOpen example. Solve the whole restricted game, then select
//! raise-first-in, facing-open and opener vs 3-bet decisions for inspection.
use serde_json::{json, Value};
use solver::preflop::{
    equity::{class_label, EquityTable, EXACT_PATH, NUM_CLASSES},
    PreflopConfig, PreflopSolver,
};
use std::{env, sync::Arc};

fn collect(
    solver: &PreflopSolver,
    path: &mut Vec<usize>,
    raises: usize,
    opener: Option<usize>,
    nodes: &mut Vec<Value>,
    totals: &mut Value,
) -> Result<(), String> {
    let view = solver.node_view(path)?;
    if view.kind != "action" || view.strategy_note.is_some() || view.branch_probability < 0.001 {
        return Ok(());
    }
    let actor = view.actor.unwrap();
    // After a 3-bet, follow the folds back to the original opener.
    let selected = raises < 2 || Some(actor) == opener;
    if selected {
        let sigma = view.strategy.as_ref().ok_or("missing policy")?;
        let reach = view.reach.as_ref().ok_or("missing reach")?;
        let mut actions = vec![];
        for action in &view.actions {
            actions.push(match action.kind.as_str() {
                "fold" | "call" => json!({"id":action.kind}),
                "raise" => json!({"id":"raise","toMbb":mbb(action.to)}),
                "jam" => json!({"id":"allIn"}),
                _ => return Err(format!("unexpected action {}", action.label)),
            });
        }
        let mut hands = json!({});
        for h in 0..NUM_CLASSES {
            let p: Vec<_> = (0..actions.len())
                .map(|a| sigma[a * NUM_CLASSES + h])
                .collect();
            hands[class_label(h)] = if reach[h] == 0.0 {
                json!({"unreachable":true})
            } else {
                json!({"p":p,"reach":reach[h]})
            };
        }
        let mut history = vec![];
        let mut id = view.positions[actor].clone();
        for step in &view.history {
            if let Some(i) = step.chosen {
                let a = &step.actions[i];
                history.push(json!([step.actor_pos, a.kind, mbb(a.to)]));
                if a.kind == "raise" {
                    id.push_str(&format!("-vs-{}-{}", step.actor_pos, mbb(a.to)));
                }
            }
        }
        if raises == 0 {
            id.push_str("-rfi");
            let open = view
                .actions
                .iter()
                .find(|a| a.kind == "raise")
                .ok_or("no open")?;
            eprintln!("{id} GTOpen aggregate: {:.5}%", open.freq * 100.0);
        }
        // Independent, reach-weighted aggregates returned by the solver, for
        // checking the translated rows after a round trip through the app.
        totals[&id] = json!(view.actions.iter().map(|a| a.freq).collect::<Vec<_>>());
        nodes.push(
            json!({"id":id,"actor":view.positions[actor],"history":history,
                           "actions":actions,"hands":hands}),
        );
    }
    if raises == 2 && selected {
        return Ok(());
    }
    // Selection only: no actions removed from an exported decision.
    for (i, action) in view.actions.iter().enumerate() {
        let raised = match action.kind.as_str() {
            "fold" => false,
            "raise" if raises < 2 => true,
            _ => continue,
        };
        path.push(i);
        let first = if raised {
            opener.or(Some(actor))
        } else {
            opener
        };
        collect(
            solver,
            path,
            raises + usize::from(raised),
            first,
            nodes,
            totals,
        )?;
        path.pop();
    }
    Ok(())
}

fn mbb(bb: f64) -> u32 {
    let value = bb * 1000.0;
    assert!(value >= 0.0 && value.fract() == 0.0);
    value as u32
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<_> = env::args().collect();
    if args.len() != 10 {
        return Err("Use tool/gtopen/generate.sh".into());
    }
    let seats: usize = args[1].parse()?;
    let depth: u32 = args[2].parse()?;
    let iterations: u32 = args[3].parse()?;
    let rake: u32 = args[4].parse()?; // basis points
    let cap: u32 = args[5].parse()?; // thousandths of a BB
    let revision: u32 = args[6].parse()?;
    if !(4..=6).contains(&seats)
        || !matches!(depth, 100 | 200)
        || iterations < 100
        || revision == 0
        || rake > 10000
        || (rake == 0) != (cap == 0)
    {
        return Err("invalid depth, iterations, revision, or rake/cap".into());
    }
    let cfg: PreflopConfig = serde_json::from_value(json!({
        "positions": &["UTG","HJ","CO","BTN","SB","BB"][6-seats..],
        "posts": &[0.,0.,0.,0.,0.5,1.][6-seats..],
        "stack":depth,"limp":false,"open_raises":[3],"raise_mults":[3],
        "max_raises":4,"allin_threshold":0.4,"card_removal":true,
        "rake_pct":rake as f64/100.0,"rake_cap":cap as f64/1000.0,"no_flop_no_drop":true,
        "realization":"leafnet","leaf_net":"v4","leaf_net_3p":"v1"
    }))?;
    let eq = Arc::new(EquityTable::load_or_build_exact(EXACT_PATH));
    let mut solver = PreflopSolver::new(cfg, eq)?;
    for _ in 0..iterations {
        if !solver.try_iterate() {
            return Err("solver stopped early".into());
        }
    }
    let gaps = solver.br_gaps();
    if !gaps.iter().all(|v| v.is_finite()) {
        return Err("invalid best-response gap".into());
    }
    eprintln!("{iterations} iterations; model best-response gaps by seat (BB): {gaps:?}");
    let mut nodes = vec![];
    let mut totals = json!({});
    collect(&solver, &mut vec![], 0, None, &mut nodes, &mut totals)?;
    if nodes
        .iter()
        .filter(|n| n["id"].as_str().unwrap().ends_with("-rfi"))
        .count()
        != seats - 1
    {
        return Err("missing opening decisions".into());
    }
    let pack = json!({
        "schemaVersion":1,"packId":format!("gtopen-{seats}-{depth}-nfnd-{rake}-{cap}"),
        "revision":revision,"status":"unverified","seats":solver.cfg.positions,
        "stackMbb":depth*1000,"blindsMbb":[500,1000],"anteMbb":0,"openToMbb":3000,
        "tree":"Restricted: no limps; 3 BB / 9 BB / 27 BB / jam; flat calls allowed",
        "rake":{"percent":solver.cfg.rake_pct,"capMbb":cap,"rule":"No flop, no drop","dropMbb":0},
        "source":{
            "name":"GTOpen experimental","attribution":"Local run of https://github.com/Linusteller/GTOpen",
            "solverBuild":args[7],"exportDate":args[8],"permittedUse":"Private evaluation only",
            "postflopModel":"HU LeafNet v4; 3-way v1; 4+ showdown approximation",
            "evConvention":"No per-action EV exported",
            "qualityNotes":"Unverified model; flatting may be too tight. No equilibrium guarantee. Branch probability cutoff 0.001.",
            "settings":{"openToMbb":3000,"flatCallCapMbb":depth*1000,
                "iterations":iterations,"config":solver.cfg,"modelGapsBb":gaps,
                "actionFrequencies":totals},
            "redistributable":false,"personalBackup":false
        },
        "nodes":nodes
    });
    std::fs::write(&args[9], serde_json::to_vec(&pack)?)?;
    Ok(())
}
