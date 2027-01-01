// Compiled as an example inside the pinned GTOpen workspace. Only the
// training answers cross the process boundary, never the multi-GB arenas.
use solver::{Solver, Spot, Storage};
use std::{env, fs, sync::Arc};

#[cfg(feature = "gpu")]
fn solve(s: &mut Solver, limit: u32, target: f64) -> Result<f64, String> {
    let _turn = solver::gpu_turn::take();
    let (free, total) = solver::gpu::vram_info_mb()
        .ok_or("CUDA unavailable. Check the NVIDIA driver and CUDA 12 NVRTC library.")?;
    let budget = free.saturating_sub(1024).min(total * 88 / 100) * 1_000_000;
    let mut gpu = solver::gpu::GpuSolver::new_auto(s, budget)?;
    loop {
        gpu.iterate()?;
        if gpu.iteration % 10 == 0 || gpu.iteration >= limit {
            let pct = gpu.exploitability(s)? / s.spot.tree.config.starting_pot * 100.;
            println!("iter {} exploitability {pct:.4}% pot", gpu.iteration);
            if pct <= target || gpu.iteration >= limit {
                gpu.sync_to_cpu(s)?;
                return Ok(pct);
            }
        }
    }
}

#[cfg(not(feature = "gpu"))]
fn solve(s: &mut Solver, limit: u32, target: f64) -> Result<f64, String> {
    let opts = solver::RunOptions {
        max_iterations: limit,
        target_exploit_pct: target,
        check_every: 10,
    };
    let result = s.run(&opts, &false.into(), |p| {
        println!(
            "iter {} exploitability {:.4}% pot",
            p.iteration, p.exploit_pct_pot
        );
    });
    Ok(result.exploit_pct_pot)
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<_> = env::args().skip(1).collect();
    let [input, output, iterations, target] = args.as_slice() else {
        return Err("expected: config.json export.json iterations target_pct".into());
    };
    if cfg!(feature = "gpu") != (env::var("SOLVER_GPU").as_deref() == Ok("1")) {
        return Err("solver compiled for the wrong device; rebuild it".into());
    }
    let target: f64 = target.parse()?;
    let spot = Spot::new(serde_json::from_slice(&fs::read(input)?)?)?;
    let mut solver = Solver::with_storage(Arc::new(spot), Storage::Compressed);
    let pct = solve(&mut solver, iterations.parse()?, target)?;
    println!(
        "done: iter {} exploitability {pct:.6}% pot",
        solver.iteration
    );
    if !pct.is_finite() || pct < 0. || pct > target {
        return Err("exploitability target not reached".into());
    }
    solver.ensure_symmetric();
    fs::write(output, serde_json::to_vec(&exporter::export(&solver)?)?)?;
    Ok(())
}
