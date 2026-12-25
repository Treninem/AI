#pragma once
// Portable decision boundary; Windows evidence acquisition is separate.
namespace p1 {
enum class Root { none, running, exited, unknown };
enum class Job { none, active, empty, unknown };
enum class Endpoint { clear, owned, foreign, unknown };
enum class Decision { confirmed_empty, pending, quarantined };
enum class PriorEpoch { isolated_fresh, unresolved };
struct Evidence { Root root=Root::unknown; Job job=Job::unknown; Endpoint endpoint=Endpoint::unknown; bool exclusive_bind=false; };
inline Decision decide(const Evidence &e) noexcept {
    if(e.root==Root::unknown || e.job==Job::unknown || e.endpoint==Endpoint::unknown || e.endpoint==Endpoint::foreign)
        return Decision::quarantined;
    if(e.root==Root::none || e.job==Job::none) {
        return e.root==Root::none && e.job==Job::none && e.endpoint==Endpoint::clear && e.exclusive_bind
            ? Decision::confirmed_empty : Decision::quarantined;
    }
    if(e.root==Root::running && e.job==Job::empty) return Decision::quarantined;
    if(e.root==Root::exited && e.job==Job::empty) {
        return e.endpoint==Endpoint::clear && e.exclusive_bind ? Decision::confirmed_empty : Decision::quarantined;
    }
    return e.job==Job::active ? Decision::pending : Decision::quarantined;
}
inline bool can_launch(PriorEpoch prior, bool latched_quarantine, const Evidence &e) noexcept {
    return prior==PriorEpoch::isolated_fresh && !latched_quarantine && decide(e)==Decision::confirmed_empty;
}
} // namespace p1
