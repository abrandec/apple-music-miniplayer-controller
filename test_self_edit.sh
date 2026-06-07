#!/bin/bash
CACHED_TITLE="NewTitle"
echo "Current cache is: $CACHED_TITLE"
sed -i '' "s/^CACHED_TITLE=\".*\"/CACHED_TITLE=\"NewTitle\"/" "$0"
echo "Done!"
