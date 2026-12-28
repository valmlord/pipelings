# The checks of this project, run by verify.sh from the top of the checkout. The file is run as code.
# One `step` per check that CI runs, selected by the paths the change touches. A change that no check
# covers fails verify.
#
# Available: step <name> <command...>, has_change <regex>, existing_changed <regex>,
# need_dir <dir> <hint>, $IS_BASELINE, $BASE, $CHANGED, $REPO_DIR.
#
# Example, for a Node project:
#
#   unit() { need_dir node_modules "npm ci" || return 1; npm test --silent; }
#   if [ "$IS_BASELINE" -eq 1 ] || has_change '^(src|test)/'; then step unit unit; fi

# <fill in: the steps of this project>
