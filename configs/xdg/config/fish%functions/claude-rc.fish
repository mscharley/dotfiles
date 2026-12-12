function claude-rc --description 'Run claude remote-control, then clean up its bridge worktrees'
	claude remote-control --no-create-session-in-dir --spawn worktree $argv
	set -l rc $status

	for wt in .claude/worktrees/bridge-*
		git worktree remove $wt >/dev/null 2>&1
	end

	return $rc
end
