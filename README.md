# scanimage_zstack_tools
Record high quality in vivo z stacks and assemble them using image registration after acquisition

Requires MATLAB R2021a or later and the Image Processing Toolbox.


# Producing a z-stack from time series data
You have a time series of functional data with data obtained from multiple planes. 
From this you want to produce a z-stack. 
Run:

```matlab
 OUT=zstack.timeseries2zplanes(filename,1);
```

Where the second input argument is the channel to use for registration. 
If the dataset has more than one channel, the remaining channels are registered using coefficients calculated from the named channel. 
To save data there is currently no elegant writer function, just do:


```matlab
 zstack.io.writeSignedTiff(int16(OUT(1).mean_z),'zstack_red_chan.tiff')
 zstack.io.writeSignedTiff(int16(OUT(2).mean_z),'zstack_green_chan.tiff')
 ```

Note: 
1. The need to cast as int16. ScanImage writes as signed ints.
2. In this case the first index is the red channel and the second is the green channel. This is rig-dependent and yours could be the other way around or you may even have more than two channels. 

# Producing a z-stack from a slow stack
You have a ScanImage z-stack with several frames per slice, possibly split over several files.
Register and average each slice, then register the slices to one another, with:

```matlab
 zstack.zplanes2tiff(filename, 2, 'path/to/anat', 'sub-001_ses-001', {'red', 'green'});
```

Where the second input argument is the channel to use for registration, the third is the folder to
save in (which must exist), the fourth is the start of every output file's name, and the fifth
labels each saved channel, in the order ScanImage saved them.

Output names follow [NeuroBlueprint](https://neuroblueprint.neuroinformatics.dev). The call above
saves these files in `path/to/anat`:

| File | Contents |
|---|---|
| `sub-001_ses-001_data-zstack_channel-red.tiff` | The registered stack, one file per channel |
| `sub-001_ses-001_data-zstack_channel-red.json` | That file's metadata: the acquisition settings, the inputs used and values derived during the run. Also saved in the TIFF's `Software` tag; see `help zstack.zplanes2stack` |
| `sub-001_ses-001_data-slices.csv` | One row per slice: its z position, the shift applied to bring it into line with slice 1, the step from the previous slice, and how many of its frames the within-slice registration left unshifted |
| `sub-001_ses-001_software-zplanes2tiff_datetime-<yyyymmddTHHMMSS>.log` | Log of the run, ending with a `Result:` line (SUCCESS, FAILED or ERROR) |

To get the registered stack without saving it, use `zstack.zplanes2stack(filename, 2)`.


# Recording a zstack easily in ScanImage
Use the tool `zstack.record`. Instructions: `help zstack.record`
