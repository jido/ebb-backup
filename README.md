# Ebb backup tool

The `ebb` project aims to provide tools to backup file revisions in a local repository that can be replicated to safe location.
It is designed to be predictable and usable without prior version management experience.

## Commands

```
ebb touch <file...>    (to)
```

Update the specified file(s) in current repository.
If the repository does not exist, prompts for a repository name. The default is the name of the folder from which the command is run (at the filesystem root, the disk label when one can be read, otherwise "repository").
If the file is not backed up yet, the file is added to the repository.
If the file is in the local repository but not synced yet, the command syncs the file from backup.

When the argument is a directory, this command only affects files which are already backed up.

*

```
ebb list    (ls)
```

List files in the current directory with their backup status.
The command also accepts file paths to list the status of specific files or directories.

*

```
ebb copy <source...> <target>    (cp)
```

Copy files from the source location(s) to the target directory.

If the target directory is backed up, adds the files to the repository.
If it is not backed up, prompts to create a repository at that location.

*

```
ebb move <source...> <target>    (mv)
```

Move files from the source location(s) to the target directory.

If the source location is backed up, removes the files from the source repository.
If the target directory is backed up, adds the files to the target repository.
If neither is backed up, prompts to create a repository at the target location.

*

```
ebb remove <file...>    (rm)
```

Delete the specified file(s).
If the file was backed up, it is removed from the repository but its history is preserved.

*

```
ebb restore <file...>    (re)
```

Restore the files to a backed up revision.
Lists the files that were modified since last backup and asks for confirmation.
Files missing from the repository are deleted on restore.

This command accepts a list of files to restore back. When an argument is a directory, the command only affects backed up files.

*

```
ebb skip <file...>    (sk)
```

Skip the selected file(s).
A skipped file is not backed up, does not appear in the output of `ebb ls` and is not included when using the `--files` option.

The *_ignore.ebb* file is skipped by default and contains file patterns which should be skipped in all the branches.
Use `ebb touch` to remove files from the skipped list.

*

```
ebb freeze    (fz)
```

Stop updating the current branch in the repository.
If an ebb command attempts to modify the repository, prompts for a new branch name then switches to it.

The command also accepts a branch name as argument to freeze it.

*

```
ebb unfreeze    (uz)
```

Allow updating of the current branch in the repository.
The command also accepts a branch name as argument.

*

```
ebb update    (up)
```

Start updating the current branch in the repository, equivalent to `ebb unfreeze` in its basic form.
The command can also be used to switch to a different branch to update from. If the branch to update was frozen it gets unfrozen.

If a change is specified which is not the latest, prompts for a new branch name then switches to it.

*

```
ebb merge    (me)
```

Merge the current branch with the parent branch.
The current branch switches to the parent branch. If it was frozen it is allowed to update again.
The parent branch receives the latest changes from current branch. If the merge generates conflicts, prompts the user to resolve them.

*

```
ebb edit    (ed)
```

Edit the change description of the last update in current branch.
The command also accepts a search pattern to find an older change description for editing.

*

```
ebb diff
```

Display the differences between the current files and backed up files.
If a file is not text its backup is copied to a temporary location so it can be compared.
The command prompts to delete temporary files when it is done.

The command also accepts file paths to display the differences for specific files or directories.

*

```
ebb log
```

Display the history of changes. 
The command also accepts file paths to display the history of specific files or directories.

If no changes number is specified, prompts the user. The default option is to deplay all changes.

*

```
ebb flow
```

Display the branches which can be updated and their relations.

*

```
ebb clone <url>
```

Clone a repository from a source location.

If a repository with the same name already exists, prompts to rename the cloned repository. 

*

```
ebb clone . <url>
```

Clone the local repository to a target location. All backed up files are uploaded to the location.

If a repository with the same name already exists at the target location, prompts for a new remote name before cloning.

*

```
ebb push    (ph)
```

Push the latest changes in current branch to the repositories related by cloning.
If the local repository is not up to date with the remote repository, prompts to pull and merge changes.

The command also accepts a remote repository location or name and a list of local file or directory paths as argument.

*

```
ebb pull    (pl)
```

Pull the latest changes from the repositories related by cloning.
The command also accepts a remote repository location or name and a list of remote file or directory paths as argument.

If the remote branch is different from current branch, prompts to switch branch. 


## Flags

```
--show    (-s)
```

Show what the command will do but don't perform any action.

*

```
--detail    (-d)
```

Show in detail what the command will do but don't perform any action.

When showing an edit or a merge, give the differences for each file. When displaying a log list all the affected files.

*

```
--tree    (-r)
```

When an argument is a directory, applies the command to all its subdirectories.

*

```
--files    (-i)
```

When an argument is a directory, applies the command to the files inside the directory instead.
That includes files which are not backed up.

*

```
--all    (-a)
```

Equivalent to `--tree --files`.

*

```
--purge
```

When deleting files, delete their history too. 
When restoring files, delete the history of later revisions up to the point the files are restored from.

When updating from a past revision, delete all newer revisions. It saves from creating a new branch.

*

```
--changes <number>    (-c)
```

Set the number of changes the command applies back to. Default is one.

When the command is applied to a path, only counts changes which involve that path.
The `ebb log` command is used to display a history of changes for specific paths.
As an exception, `ebb log` without this flag asks whether to show all changes
(the default) or just a few; `--auto` logs everything without asking, which is
the way to use it non-interactively, and `--show log` only reports how many
changes would be displayed.

*

```
--from <repo:branch@change>    (-f)
```

Select the repository and/or source branch and/or change.
If the change is not from the selected branch, takes the branch state from when it was made.

*

```
--sync    (-y)
```

If used with update, synchronise all the files with the latest revision in the branch.

When merging, do not end current branch and just synchronise it with the parent branch.
The current branch does not switch. The parent branch is not updated.

When cloning a repository the remote files are copied locally.

When pulling remote changes they are merged into current branch. If the merge generates conflicts, prompt to resolve them.

When pushing local changes pull and merge changes from the remote repositories.
If there are remote changes prompt to confirm the push.
If there are merge conflicts abort the push and prompt to resolve them.

*

```
--opt-out    (-p)
```

Do not prompt to create a repository.

*

```
--auto    (-u)
```

Select the default answer to the prompts.

*

```
--help    (-h)
```

Display the usage screen (which shows the ebb version), or the help screen for the specified command, e.g. `ebb --help edit` or `ebb edit --help`.


## Examples of use

Create a repository with all the files in current directory and its subfolders

```
ebb --all touch .
```

*

Move "Quarter.txt" to the current directory and back it up

```
ebb mv ../Quarter.txt .
```

*

Restore file "Report.doc" from last backup

```
ebb restore Report.doc
```

*

Replace the files in current directory and its subfolders with the backup from second to last change

```
ebb --all --changes 2 restore .
```

*

Select "main" as the working branch and synchronise all the files on disk with that branch

```
ebb --from main --sync update
```

*

Show the change descriptions that contain the text "release-4.6"

```
ebb --show edit 'release-4\.6'
```

*

List the last ten changes

```
ebb --changes 10 log
```

*

Display the branches that can merge into "3rd-trimester" and their parents

```
ebb --from 3rd-trimester flow
```
