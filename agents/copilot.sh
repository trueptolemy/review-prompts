#!/bin/bash
#
# Agent setup script for GitHub Copilot.
#
# Sourced by setup.sh to configure where skills and slash commands are
# installed. Exports the install paths and skill filename expected by the
# agent; additional per-agent setup steps (if any) can be added here.

export SKILL_BASE_DIR="$HOME/.copilot/skills"
export COMMANDS_DIR="$HOME/.copilot/commands"
export SKILL_FILE_NAME="SKILL.md"

# Copilot discovers slash commands only when they are installed as
# individual skills under SKILL_BASE_DIR/<command>/SKILL.md.
export INSTALL_COMMANDS_AS_SKILLS=true
